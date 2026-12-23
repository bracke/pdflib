# Specification

The normative specification is `../pdflib_implementation_plan.md`. This file records decisions made
during implementation that refine it.

- D1 (phase 1): i18n is not a dependency (it needs a ~313 MB runtime data directory and lacks case
  folding and bidi); search folding/NFC will use a narrowly scoped internal implementation with pinned
  Unicode data (see DEPENDENCIES.md).
- D1a (phase 13): implemented as `Pdflib.Internal.Unicode`: canonical decomposition (Hangul
  algorithmic), full case folding (status C and F, no Turkic T), canonical ordering and composition
  with the full composition exclusions, White_Space and word-character (L, M, N, Pc) classes. Search
  compares NFD → fold → NFC → white-space-collapsed text; every normalized scalar keeps the range of
  original characters it came from, so matches map back to clusters. Conformance: all of
  NormalizationTest-17.0.0 (P13-01).
- D2 (phase 1): `gnat_native = "=15.2.1"`; its gnatls reports `15.2.0`, which check_all accepts.
- D3 (phase 1): tools are a separate `tools/` crate (`pdflib_tools`) as §6 specifies.
- D4 (phase 4): hybrid files (ISO 32000-1 §7.5.8.4). A /XRefStm stream belongs to the same revision
  as its classic table and is merged before /Prev is followed. It supplies entries the table omits or
  lists as free; an in-use table entry that the stream contradicts is `Invalid_Document`
  (`pdf.syntax.xref_malformed`) rather than either side winning silently.
- D5 (phase 4): references to an object number that no revision lists, to a free entry, or with a
  generation different from the newest in-use entry resolve to null with warning
  `pdf.syntax.object_missing` (ISO 32000-1 §7.3.10). A listed object whose bytes are not the expected
  indirect object (wrong header, generation or offset) is `Invalid_Document`.
- D6 (phase 4): the tail is the last 1,024 bytes. After the last `%%EOF` only PDF whitespace
  (NUL, HT, LF, FF, CR, space) is tolerated; `startxref`, one integer and `%%EOF` must be in that region.
  The header `%PDF-M.m` must start at offset 0; accepted versions are 1.0-1.7 and 2.0. No
  reconstruction by scanning.
- D7 (phase 4): any `/Encrypt` in the effective trailer is `Encrypted_Document`
  (`pdf.syntax.encryption_present`), decided before the catalog or any other ordinary object is
  parsed. No decryption is implemented.
- D8 (phase 5): page tree. Every node is an indirect /Type /Pages or /Page dictionary reached once
  (a second visit, whether a cycle or a shared node, is `Invalid_Document`); a /Parent naming another node
  is an error and a missing /Parent a warning; /Count mismatches are warnings and the index holds the pages
  actually found (never allocated from /Count). The catalog must have /Type /Catalog.
- D9 (phase 5): page geometry. MediaBox is required (inherited); CropBox is intersected with MediaBox and
  an empty intersection is `Invalid_Document`; BleedBox/TrimBox/ArtBox default to CropBox, are clipped to
  MediaBox, and an invalid one is a warning that takes the default. Rotate must be an integer multiple of
  90 (a real such as 90.0 is rejected). UserUnit must be in (0, 75000]. Canonical page space is the
  rotated crop box (§7.3). Pixel sizes round outward except within 1e-9 relative of an integer.
- D10 (phase 5): metadata. Info dates accept a missing `D:` prefix and missing final apostrophe;
  absent components are reported by `Precision` and `Zone = Unspecified`, never filled in. UTF-16 language
  escapes are removed. XMP is returned as raw bytes bounded by `Decoded_Stream_Bytes` (which also bounds
  unfiltered streams) and is never parsed.
- D11 (phase 15, user decision 2026-12-22, deviates from plan §6.2 "out-of-context operators are
  malformed"): `n` with no operands at page level (no path object open) is accepted as a no-op with a
  Warning `pdf.content.operator_context_invalid` at its offset, in Strict and Best_Effort alike, because
  it paints nothing and changes no state. PGF/TikZ ends every picture this way, so without it such pages
  were Invalid_Document. Only `n` is accepted, only at page level: `S s f F f* B B* b b*` outside a path
  object, `n` inside a text object and `n` with operands stay Invalid_Document.
- D12 (after phase 16, user decision 2026-12-22, deviates from the plan's "Deferred, not part of
  V1: ... Type 3 font glyphs" and its font table row "Type3 | Deferred"): Type3 glyph procedures are run. A procedure is content run inline in
  the graphics state of the shown string, CTM = FontMatrix × (size × horizontal scale, size, rise) × text
  matrix × CTM, outside any text object, balanced on its own; it begins with `d0` or `d1` (else
  `Font_Invalid`); `d0`/`d1` anywhere else stay `Operator_Context_Invalid`. After `d1` the colour
  operators, `sh` and images other than stencil masks are `Font_Invalid` (ISO 32000-2 §9.6.4) and the
  glyph paints in the text's colours; the `d1` box becomes the cluster's ink. Resources: the font's
  /Resources, else those of the content showing the text. Advances come from /Widths, never from `d0`/`d1`.
  Each procedure counts as one level of Nested_Forms, and a procedure reached again while it runs is
  `Object_Cycle`. Invisible mode 3 runs nothing. The rendering mode otherwise has no effect on Type3 text,
  following the PDF Reference 1.7 (§5.2.5: the mode "has no effect on text displayed in a Type 3 font";
  whether ISO 32000 keeps that note was not verified): modes 4–6 paint as 0–2, mode 7 paints nothing
  as mode 3 does, and Type3 text adds nothing to a text clip, so a text object whose clipping text is all
  Type3 clips nothing. (Until 2026-12-22 the clipping modes were `Feature_Unsupported`.) Text that a
  procedure shows is drawn but marked as program text and not extracted. Malformed procedures fail the
  build in both modes, as malformed forms do. No PostScript or other code is run: the procedures use the
  fixed content operator set.
- D13 (after phase 16, user decision 2026-12-22, deviates from the plan's "Deferred, not part of V1:
  ... embedded legacy Type 1/PFB/PFA" and its font table "No PFA/PFB interpreter or embedded Type1
  FontFile"): embedded Type 1 programs (FontFile) of simple fonts are drawn, read by textrender's
  `Load_Type1` (added upstream with the user's authorization). Only fixed tokens are read: /FontMatrix and
  /Encoding of the clear text, /lenIV, /Subrs and /CharStrings of the decrypted private part. Charstrings
  run with no PostScript: OtherSubrs 0–2 (flex) and 3 (hint replacement, which selects subroutine 3, as no
  hints are applied) are native; any other OtherSubr returns its arguments to `pop`, as a renderer without
  that procedure does. The program's built-in encoding is used when /Encoding names no base. The stream's
  /Length1 locates the encrypted part when the clear text ends at `eexec`; otherwise `eexec` is found.
  Glyph_Operations, Glyph_Subroutine_Depth and Glyph_Outline_Points bound each glyph as for CFF; Font_Bytes
  bounds the program, and four times its size plus 512 bytes is reserved for textrender's rebuilt copy. An
  unreadable program is Font_Invalid. A Type 1 program in a composite font stays Font_Unsupported.
- D14 (after phase 16, 2026-12-22, deviates from the plan's font table, which listed CFF2 as
  unsupported): OpenType programs with a CFF2 table (FontFile3 /OpenType) are drawn by textrender, at a
  variable font's default instance: `blend` keeps its default values and no variation coordinates are
  applied, since a PDF names no instance. CFF2 has no glyph names or encoding, so a simple font's glyphs
  come through the program's (3,1) cmap from the glyph name's Unicode value, and a CIDFont's CID is the
  glyph index. Glyph_Operations, Glyph_Subroutine_Depth and Glyph_Outline_Points bound each glyph as for
  CFF.
- D15 (after phase 16, 2026-12-22, deviates from the plan's font table, which listed bitmap-only programs
  as unsupported): a TrueType or OpenType program with bitmap strikes and no outlines is drawn. Its glyphs
  are chosen through the cmap as TrueType glyphs are. A display list has no resolution, so each glyph uses
  the largest strike holding it and is listed once per build as an image over the box the strike's
  metrics give (bearings and size divided by the strike's ppem), and rendering scales it. EBDT coverage,
  read by textrender (commit fcb8eb9), is a stencil in the fill colour, the stroke colour in mode 1;
  CBDT and sbix PNG keep their colours, are preferred when a font has both, and are decoded by pdflib's
  own PNG decoder, since textrender has no inflate. Text shown in a clipping mode is Feature_Unsupported:
  a picture has no outline to join a clip. A glyph no strike holds is Glyph_Missing; an unreadable
  bitmap or PNG is Font_Invalid, and a decoded glyph image's planes count against Work_Bytes until the
  font is released. sbix JPEG and TIFF glyphs counted as missing until D20.
- D16 (after phase 16, 2026-12-22, deviates from the plan's colour table, which deferred Separation and
  DeviceN and allowed a later profile "only if finite non-script tint transform is supported"):
  Separation and DeviceN are drawn the way ISO 32000-2 §8.6.6.4–5 says a device without the named
  colorants draws them, through the tint transform to the alternate space. Only function types 0, 2 and
  3 are run; a Type 4 tint transform is still Unsupported_Feature (§5), so nothing is scripted. The
  colorant names are not matched against any device: there are no separations, overprint is not
  simulated, and NChannel /Colorants and /Process entries are not used. The result is flagged
  Approximate_Colour, as the plan requires ("do not silently map"). /None makes no marks, as the
  standard requires; /All is drawn through its tint transform. A value holds at most 8 colorants
  (Colour_Spaces.Max_Components; type 0 functions accept 8 inputs and 8 outputs to match); more are
  Unsupported_Feature. Tint transforms are parsed into the display list's function store, which also
  holds shading functions, so shadings in these spaces evaluate at render time; an indirect function is
  parsed once per store and input/output count, and what parsing adds to the store is reserved from the
  page's memory budget. Transparency groups and soft masks may not use these spaces (ISO 32000-2
  §11.6.6), nor may an image's soft mask.
- D17 (after phase 16, 2026-12-22, deviates from the plan's colour rules, "Do not execute ICC profile
  functions or claim managed color", and from its deferral of "full ICC color management"): ICCBased
  spaces are converted through their embedded profile. A profile is data, not a program: its curves,
  tables and matrices are read by a bounded reader (Pdflib.Internal.ICC) that checks every offset and
  count against the profile's declared size, and nothing in it is executed. Only the device-to-PCS
  direction is read: A2B1 (relative colorimetric), else A2B0, as lut8, lut16 or lutAtoB, else the
  matrix/TRC or gray TRC models. The connection-space colour is converted to sRGB with Bradford
  adaptation from D50 to D65 and no black-point compensation, so one intent (relative colorimetric) is
  used for every rendering intent, as before (D22 now reads each intent's table). This is a conversion
  to sRGB, not managed colour output: no output profile (D23 adds a caller's), soft proofing, gamut
  mapping or perceptual intent tables of an output device are involved, and no colour-management claim
  is made beyond that. Lab and XYZ PCS values are decoded with
  the ICC.1 encodings (version 2 lut16 Lab with L* 100 at 0xFF00; version 4 and lut8 Lab; u1Fixed15
  XYZ). Table entries count against Function_Samples, so a profile's size is bounded like a sampled
  function's; profiles live in the display list's function store and are read once per stream there.
  Profiles that cannot be used fall back to the plan's previous behaviour (Alternate or N, flagged
  ICC_Profile_Not_Applied and Approximate_Colour), with a warning naming why.
- D18 (after phase 16, 2026-12-22, deviates from the plan's annotation rows, "Supported static normal
  appearances" and "No synthetic dynamic form features"): an annotation without appearance stream whose
  look ISO 32000-2 §12.5 defines by geometry is drawn from its own entries. Pdflib.Internal.Appearances
  turns /Rect, /L, /Vertices, /InkList, /QuadPoints, /C, /IC, /BS, /Border, /RD, /LE, /LL, /LLE, /LLO,
  /CA and a Widget's /MK /BG and /BC into a content stream of path operators in default user space,
  and the content compiler runs it like any appearance (every operator check, limit and the Best_Effort
  per-annotation recovery apply). Nothing from the document is executed or interpreted beyond these
  numbers, colour arrays and names. No text is ever synthesized: appearances that consist of text or
  icons (Text, FreeText, Stamp, Caret, FileAttachment, Sound, Redact, Line captions), and Widgets whose
  field would show a value, a caption, an icon, a list or a checked state stay Annotation_Appearance_Missing,
  so form values are still never rendered from field data (the plan's "no synthetic dynamic form
  features" holds for anything a field shows). Where the standard leaves colour open, a missing /C
  strokes black and a Highlight is yellow; Link borders are drawn only with a non-empty /C, since a
  link's /Border defaults to a visible width. A positive /LL puts the line on the left of its direction,
  as Acrobat and PDFBox do (the standard's text says clockwise). QuadPoints are read in the corner order
  viewers use (upper left, upper right, lower left, lower right). The beveled and inset border styles
  are drawn solid, and /Border corner radii are ignored.
- D19 (after phase 16, 2026-12-23, deviates from the plan's image rows, which deferred JPXDecode and
  JBIG2Decode): both are decoded by native Ada decoders added to jpeglib for pdflib (Jpeglib.JPEG2000,
  ISO/IEC 15444-1 Part 1; Jpeglib.JBIG2, ITU-T T.88 generic decoding procedures), through
  Pdflib.Internal.JPX and Pdflib.Internal.JB2. JPXDecode follows ISO 32000-2 §7.4.10 and §8.9.5:
  /BitsPerComponent and /Decode are ignored (except /Decode of an image mask); without /ColorSpace the
  space comes from the data (JP2 enumerated greyscale, sRGB or CMYK; sYCC converted to RGB; an ICC
  colour specification applied like an ICCBased stream, falling back to the channel count with
  ICC_Profile_Not_Applied when unusable; other enumerated spaces and raw codestreams by channel count,
  the former flagged); with /ColorSpace the data's specification is ignored and the channel counts must
  agree (Image_Invalid). A JP2 palette and component mapping are applied by the decoder; an /Indexed
  /ColorSpace takes the single channel's unscaled values. Colour channels follow a cdef association
  that numbers them, else the channel order; opacity channels are ignored unless /SMaskInData is 1 (the
  first whole-image opacity channel is the soft mask, /SMask and /Mask are ignored) or 2 (likewise, and
  the colour is un-premultiplied against black). Channels deeper than 8 bits are kept at 16; sub-sampled
  channels are replicated over their grid cells; signed channels are offset by half their range, as
  readers commonly do (the standard does not say). JBIG2Decode decodes the page of the embedded stream
  with the /JBIG2Globals segments; the image must be 1 bit per sample, and the bits are inverted so that
  0 is black, as PDF defines the filter's output. Image dimensions are checked against the profile
  before decoding; Image_Pixels, Image_Decoded_Bytes and Operation_Work_Bytes bound the decoders, which
  poll cancellation and the deadline while they run. Not decoded (Unsupported_Feature): JPEG 2000 Part 2
  (JPX extensions) and Part 15, codestreams after the first, resolution reduction; JBIG2's extended
  template, colour palettes and colour extension, and extension segments marked necessary.
- D20 (after phase 16, 2026-12-23, extends D15): sbix glyphs whose picture is a JPEG ("jpg ") or a TIFF
  ("tiff") are drawn like the PNG ones. textrender offers them only to a caller that asks
  (`Colour_Bitmap_For (..., Any_Format => True)`, commit e0626ae), reading their size from the JPEG frame
  header or the first TIFF directory. A JPEG is decoded by the DCTDecode adapter without DecodeParms;
  CMYK becomes RGB as DeviceCMYK does and the image is flagged approximate. A TIFF is decoded by
  imagelib (a new dependency, with giflib, which imagelib needs) through its public `Decode`, but only
  after `Imagelib.Detect` has identified the bytes as TIFF, so imagelib's other formats (SVG with its
  system-font lookup among them) and its file reader are never reached from a document. imagelib turns
  the picture upright by its Orientation tag, and the glyph's box is the upright picture's size, not the
  stored one the font reader reports. Both are checked against Image_Width, Image_Height and
  Image_Pixels before decoding and their planes are charged to the operation; a damaged picture is
  Font_Invalid, one that uses a feature its decoder does not read counts as missing. The DCTDecode
  adapter now maps jpeglib's limit errors to Limit_Exceeded and its unsupported-feature error to
  Filter_Unsupported (both were reported as Filter_Data_Corrupt); PDF images were not affected, since
  their limits are checked from the image dictionary first.
- D22 (after phase 16, 2026-12-23, extends D17): the rendering intent chooses the profile table that
  converts ICCBased colour. The intent is a graphics-state parameter set by `ri` and ExtGState /RI and
  restored by Q; an image's own /Intent takes precedence for that image (ISO 32000-2 §8.6.5.8, §8.9.5).
  Perceptual reads A2B0, relative colorimetric A2B1, saturation A2B2, with the ICC.1 fallbacks: an
  absent A2B1 or A2B2 uses A2B0, an absent A2B0 uses A2B1, else A2B2. Absolute colorimetric reads the
  colorimetric table and scales the result by the media white point (wtpt) over D50; a profile without
  wtpt is not scaled. Matrix/TRC and gray TRC profiles have one transform for every intent. An unknown
  intent name is relative colorimetric. The intent applies when colour paints, not when it is set: a
  change of intent converts the current fill and stroke colours again from their components (also an
  Indexed index, the initial colour and an uncoloured pattern's colour), shadings take the intent in
  force at `sh` or when their pattern is selected, and the decoded-image cache keys an image by its
  intent, so one image drawn under two intents is decoded for each. Colour that no profile converts
  (device, calibrated, Lab spaces) does not depend on the intent. Tiling-pattern cells and groups run
  with the intent of the state they start in. The profile is read once per stream; its A2B tables
  count against Function_Samples together.
- D23 (after phase 16, 2026-12-23, deviates from the plan's colour rules, "no output profile"): a caller
  may render to the device RGB of an ICC display or output profile. Pdflib.Colour_Profiles.Load reads the
  profile the caller passes (never one a document names) for one rendering intent: its B2A0/B2A1/B2A2
  tag with the D22 fallbacks (lut8, lut16 with its matrix for an XYZ connection space, lutBtoA), else the
  inverse of its colorants (a singular matrix is Invalid_Argument) and TRCs (bisection over each curve,
  taken as monotonic); absolute colorimetric divides by the media white point first. Load evaluates the
  conversion from sRGB, through the exact inverse of pdflib's own XYZ-to-sRGB step, on a 33 x 33 x 33
  lattice, and Render_Options.Output applies it to each finished pixel by trilinear interpolation,
  unpremultiplied and premultiplied again, before quantization; tiles, bands, Render_Into and
  thumbnails all pass through that step, so tiles still equal whole renders. The default No_Profile
  changes nothing. Pages are still composed in sRGB, so blending and transparency happen in sRGB and the
  result is converted, not composed in the device space; the Render_Options background is an sRGB
  colour. Only RGB profiles are read (CMYK and other spaces are Unsupported_Feature), at most 16 MiB and
  4,000,000 table entries. A loaded profile holds about 430 KiB of caller memory, outside the contexts'
  accounting, shared by its copies through a protected reference count. Checked against LittleCMS
  transicc on AdobeRGB1998 to within one level per channel (interactively, not committed).
