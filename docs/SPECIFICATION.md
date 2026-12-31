# Specification

The normative specification is `../pdflib_implementation_plan.md`. This file records decisions made
during implementation that refine it.

- D1 (phase 1): i18n is not a dependency (it needs a ~313 MB runtime data directory and lacks case
  folding and bidi); search folding/NFC will use a narrowly scoped internal implementation with pinned
  Unicode data (see DEPENDENCIES.md).
- D1a (phase 13): implemented as `Pdflib.Internal.Unicode`: canonical decomposition (Hangul
  algorithmic), full case folding (status C and F; the Turkic status T entries on request since D35),
  canonical ordering and composition with the full composition exclusions, White_Space and
  word-character (L, M, N, Pc) classes. Search compares NFD → fold → NFC → white-space-collapsed text;
  every normalized scalar keeps the range of original characters it came from, so matches map back to
  clusters. Conformance: all of NormalizationTest-17.0.0 (P13-01). Compatibility decomposition and NFKC
  were added by D35.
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
  reconstruction by scanning. Superseded by D28 when a document opens with `Repair` (the default):
  these rules then decide when the index is reconstructed; with `Repair => False` they hold as stated.
- D7 (phase 4, superseded by D24): any `/Encrypt` in the effective trailer was `Encrypted_Document`
  (`pdf.syntax.encryption_present`), decided before the catalog or any other ordinary object is
  parsed. The encryption dictionary is still read before the catalog; what follows is D24.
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
  as ISO 32000-2 §9.3.6 states for Type 3 fonts: "if text rendering mode is set to a value of 3 or 7, the
  text shall not be rendered", any other mode renders "using the glyph descriptions in the Type 3 font",
  and "If text rendering mode is set to a value of 4, 5, 6 or 7, nothing shall be added to the clipping
  path" (the PDF Reference 1.7, §5.2.5, said the mode "has no effect"): modes 4–6 paint as 0–2, mode 7
  paints nothing as mode 3 does, and Type3 text adds nothing to a text clip, so a text object whose
  clipping text is all Type3 clips nothing. (Until 2026-12-22 the clipping modes were
  `Feature_Unsupported`.) Text that a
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
  3 were run until D66, which added the calculator functions of type 4. The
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
- D21 (after phase 16, 2026-12-23, extends D18 and deviates from the plan's annotation and AcroForm rows,
  "No dynamic appearance synthesis except explicit simple fallback" and "If NeedAppearances and missing
  appearance, report explicit incompleteness rather than generate a misleading field"): by the user's
  decision, annotations without appearance stream whose look is text or an icon, and widgets whose field
  shows a value, are drawn from their entries as an explicit simple fallback. The plan's concern is met by
  keeping the fallback simple, documented and inert, not by refusing it; a viewer that shows nothing where
  a form has a value misleads too. Pdflib.Internal.Appearances (with Pdflib.Internal.Appearance_Text)
  generates a content stream with a /Font resource, run by the content compiler like any appearance, so
  every operator check, limit, font rule and the Best_Effort per-annotation recovery applies; generated
  text is extracted like other appearance text. Nothing in the document is executed: /DA is read by a
  mini-parser that keeps Tf, g, rg and k (numbers and names only; other operators are skipped with their
  operands, any other token makes the DA malformed: nothing drawn, `Object_Malformed` warning), and /RC is
  reduced to its character data (tags dropped, the five XML entities and numeric references decoded, the
  ends of p and div and br break lines). What is drawn:
  - FreeText: Rect less /RD; /C fills it (ISO 32000-2 defines no colour for the box; PDFBox's handler,
    following Acrobat, fills with /C and strokes the border and callout in the DA colour, and so does
    pdflib); the border from /BS or /Border (default width 1); /CL callout lines of 2 or 3 points with the
    /LE ending at the first point (closed endings filled with /C) when /IT is FreeTextCallout; /Contents,
    else the plain text of a /RC string (an /RC stream is not read), wrapped at spaces (a word wider than
    the line is broken), aligned by /Q, starting at the top, inset by the border width and 2 points and
    clipped to the box inside the border. A DA without Tf is Helvetica 10 (PDFBox and pdf.js default
    10); size 0 shrinks from 12 by half points to 4 until the lines fit. /DS is ignored: CSS cannot be
    applied faithfully without a style engine; /IT FreeTextTypeWriter is drawn like plain FreeText.
  - Line captions (/Cap true): /Contents in the DA font (default Helvetica) at the DA size (else 9, as
    PDFBox), in the DA colour else /C, centred on the line's middle moved by /CO; /CP Inline centres the
    text on the line and interrupts it (when the caption is shorter than the line and /CO has no vertical
    offset), /CP Top puts it above the line; the text turns with the line.
  - Text (notes): a fixed 20 x 20 icon at Rect's upper left corner (scaled down to fit a smaller Rect),
    distinct shapes for Note, Comment, Key, Help, NewParagraph, Paragraph and Insert (unknown names draw
    Note), filled with /C and outlined in black; without /C the fill is white, which PDFBox reports as
    Acrobat's behaviour. The shapes are pdflib's own simple drawings, not Acrobat's.
  - FileAttachment (PushPin, Paperclip, Graph, Tag; default PushPin) and Sound (Speaker, Mic; default
    Speaker): a 20 x 20 silhouette like the note icons, in /C, black without /C (the default fill PDFBox
    leaves its attachment icons in); an empty /C draws nothing.
  - Caret: a caret filling Rect less /RD, in /C, black without /C (the caret's size is its rectangle,
    not a fixed icon); /Sy is ignored.
  - Stamp: the label of /Name (default Draft) in Helvetica-Bold, centred and sized to fit inside a frame
    of width max(1, short side / 15). The fourteen standard names show their words in upper case ("NOT
    APPROVED"); other names show themselves. Colours, pdflib's choice (the standard gives none): NotApproved,
    Expired, NotForPublicRelease, Confidential and TopSecret red (0.8 0 0); Approved, Final and
    ForPublicRelease green (0 0.5 0); the others and unknown names blue (0 0 0.8).
  - Widgets (the field's FT, Ff, V, DA, Q, MaxLen, Opt, TI and I inherited through /Parent as ISO
    32000-2 Table 228 says, bounded at 32 levels; DA and Q default to the AcroForm's): the /MK background
    and border as in D18, then, clipped to Rect less the border width and inset 2 points more: text fields
    as one line centred vertically, multiline (Ff bit 13) wrapped from the top, comb (bit 25 with /MaxLen,
    not multiline, password or file select) one character centred in each of MaxLen cells; size 0 fills
    the height of one line (1.15 sizes) or the width, multiline text shrinks from 12; a value held in a
    stream is unavailable, /RV is used as plain text when /V is absent. A password field (bit 14) draws
    its background and border only: its value is never read for drawing. Combo boxes (bit 18) show the
    text of the option whose export value is /V (else /V itself); list boxes show /Opt from /TI, with the
    options /I selects (else those /V names) highlighted in pdf.js's selection colour (0.6 0.757 0.855).
    Check boxes and radio buttons whose state (/AS, else /V) is not Off show their /MK /CA character
    (default '4', check mark, and 'l', filled circle, the characters the user specified) in ZapfDingbats,
    the DA colour, the DA size else 0.8 of the smaller side (pdf.js's ratio), centred; radio buttons
    (bit 16) are round. Push buttons show /MK /CA centred; a push button with an /MK /I icon is
    unavailable (icons are not drawn). Signature fields draw only their background and border.
  Fonts: the DA's font name is looked up in the annotation's /DR, then the AcroForm's /DR. A simple font
  found there is used through its own encoding and widths. A Type0 or Type3 font there makes the
  appearance unavailable (two-byte encoding and glyph procedures are not generated). A name not found,
  or a font that fails to load (then with a `Font_Invalid` warning), becomes the standard 14 font the
  name suggests (Helv, HeBo, HeOb, HeBO, TiRo, TiBo, TiIt, TiBI, Cour, CoBo, CoOb, CoBO, Symb, ZaDb,
  or a standard name or alias), else Helvetica, as a Type1 dictionary in WinAnsiEncoding (Symbol and
  ZapfDingbats in their own encodings); check marks always use ZapfDingbats, Stamps Helvetica-Bold. A
  standard font is drawn from the caller's standard font directory exactly as page text is: without one,
  Strict fails with `Font_Unsupported` and Best_Effort omits the glyphs (Incomplete_Rendering). Text
  strings (PDFDocEncoding, UTF-16BE, UTF-8) are encoded through the font's code-to-Unicode mapping
  (ToUnicode, else the glyph names of its encoding and Differences through the Adobe Glyph List; the
  lowest code wins); check-box characters are codes themselves. A character without a code is shown as
  '?' when the font has one, else skipped, with one `Glyph_Missing` warning per annotation; a no-break
  space without a code is shown as a space. Widths are the font's /Widths, else the standard 14 metrics.
  Line spacing is 1.15 times the size and the first baseline sits the font's ascent below the top.
  NoZoom and NoRotate were unsupported here (Hidden, NoView, Print and /OC handling are unchanged); D25
  draws them. Unavailable (Annotation_Appearance_Missing as before): Redact, Movie, Screen, PrinterMark,
  TrapNet, Watermark, 3D, Projection, RichMedia and unknown subtypes, push-button icons, stream values,
  Type0 and Type3 /DR fonts. Sources consulted where ISO 32000-2 is silent: Apache PDFBox's annotation
  appearance handlers (PDFreeTextAppearanceHandler, PDTextAppearanceHandler, PDFileAttachmentAppearance-
  Handler, PDCaretAppearanceHandler, PDLineAppearanceHandler) and pdf.js's src/core/annotation.js. ISO
  32000-2 Table 177 defines no /IC for a free text annotation, and Table 166 lists the /C colour's uses
  (an icon's background when closed, a popup's title bar, a link's border) without FreeText, so filling
  the FreeText background with /C follows PDFBox and pdf.js rather than the standard.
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
- D24 (after phase 16, 2026-12-23, deviates from the plan's encryption row, "no password collection
  or decryption", from its dependency rule, "do not add a direct V1 dependency [on cryptolib] for
  encryption", and from its filter row, "Crypt: explicit unsupported", at the user's decision):
  documents encrypted with the standard security handler (ISO 32000-2 §7.6.4) open.
  - Handlers: /Filter /Standard with /V 1, 2 or 4 and /R 2, 3 or 4 (RC4 of 40 to 128 bits, and
    AESV2 crypt filters), and /V 5 with /R 6 (AESV3) or the deprecated Adobe /R 5. Another /Filter
    (public-key handlers), /V 3, another revision, a crypt filter whose /CFM is /None or unknown, or a
    /StmF, /StrF or /EFF naming a filter /CF lacks is `Encrypted_Document`
    (`encryption_present`). A dictionary that lacks /O, /U or /P, has /O or /U too short for its
    revision, /OE or /UE shorter than 32 bytes, a /Length that is not a multiple of 8 from 40 to 128,
    or an /Encrypt that is neither a dictionary nor a reference to one is `Invalid_Document`
    (`encryption_malformed`). Both are decided when the document opens, before the catalog.
  - Passwords: `Documents.Open_File` and `Open_Memory` take `Password`, UTF-8, default empty. It is
    tried as the owner password first, then as the user password; the owner password sets
    `Security.Info (Doc).Owner_Access`. Revisions 2 to 4 hash its PDFDocEncoding bytes (a password
    that is not valid UTF-8, or has a character PDFDocEncoding lacks, is hashed as given), padded or
    cut to 32 bytes (Algorithm 2). Revisions 5 and 6 hash its UTF-8 after a SASLprep subset: non-ASCII
    spaces (RFC 3454 C.1.2) become U+0020, the characters of B.1 are removed, and the result is NFC
    (not NFKC: compatibility characters stay as they are), cut to 127 bytes. A document that neither
    password opens is `Password_Required`: `password_missing` when none was given and the empty user
    password fails, else `password_incorrect`. The password and every key derived from it are wiped
    after use; the file key is held, wiped when the document's last reference goes.
  - Decryption: strings and streams of every indirect object are decrypted with the object's key
    (Algorithm 1; Algorithm 1.A for AES-256), except the encryption dictionary itself, cross-reference
    streams, the members of an object stream (the object stream is decrypted), the /Contents of a
    signature dictionary, metadata streams when /EncryptMetadata is false, and a stream whose first
    filter is /Crypt (its /DecodeParms /Name chooses the crypt filter; /Identity leaves it as it is).
    Embedded-file streams take /EFF's crypt filter (default /StmF); pdflib reads no embedded file,
    so that choice is untested.
    AES data is a 16-byte IV followed by CBC blocks with PKCS #5 padding; data that is not whole
    blocks, or whose padding is wrong, is `Invalid_Document` (`decryption_failed`) where it is read,
    not at open. A /Crypt filter in a document that is not encrypted stays `Unsupported_Feature`.
  - Permissions (Table 22) are reported by `Pdflib.Security.Info` and never enforced: rendering,
    extraction and search work whatever /P says. For revisions 5 and 6, /Perms is decrypted and
    compared with /P and /EncryptMetadata; a mismatch, or a revision 6 document without /Perms, is a
    warning (`permissions_inconsistent`), as the document's content is unaffected. Revisions 2 to 4
    ignore /Perms.
  - Ciphers come from cryptolib (MD5, SHA-256/384/512, AES-CBC, and `CryptoLib.RC4`, added for this
    at cryptolib def40e3), now a direct dependency. RC4 and MD5 are broken ciphers kept only to read
    old files; pdflib never encrypts.
  - Checked against MuPDF and Poppler: MuPDF 1.23.10 encrypted the committed fixtures (`mutool clean
    -E`), and the test encryptor's 40 documents (every revision and filter arrangement, with object
    streams, /Crypt /Identity streams and cross-reference streams) open in both with the same text and
    title, interactively, not committed. Two of those tools' limits are not pdflib's: MuPDF reads
    crypt filters named /StdCF only, and decrypts metadata streams even when /EncryptMetadata is false;
    Poppler reads no V4 document with identity strings and AESV2 streams.
- D25 (after phase 16, 2026-12-23): NoZoom and NoRotate annotation flags (ISO 32000-2 §12.5.3) are
  honoured instead of reported as unsupported, for appearance streams and for the appearances of D18 and
  D21 alike.
  - NoRotate: on a page with a non-zero /Rotate the appearance is placed upright about the upper-left
    corner of /Rect, which stays where the page rotation puts it; the scale of /UserUnit is kept. Decided
    when the list is built; on an unrotated page the flag changes nothing.
  - NoZoom: the magnification is the square root of the absolute determinant of the device matrix the
    list is rendered with, 1 at 72 dpi. The renderer scales the appearance by its reciprocal about the
    same corner, so its size in device pixels is the size it has at 72 dpi, whatever the resolution, in
    whole-page renders, tiles and thumbnails alike (a thumbnail therefore shows such icons relatively
    large, as the standard intends). Tiles stay identical to whole renders.
  - Text extraction, search and hit testing, which have no device, use the appearance at magnification 1.
  - Tests: exact device boxes at 36, 72 and 144 dpi, every /Rotate, both flags together, a note icon from
    D21 and tiles against the whole render (P12-02).
- D26 (after phase 16, 2026-12-23): `Display_Lists.Build` takes `Image_Resolution`, the device pixels per
  canonical unit the list is meant for; 0 (the default) changes nothing. When positive, a JPXDecode image
  XObject without /SMask or /Mask is decoded at the lowest resolution level (ISO/IEC 15444-1 B.5, through
  jpeglib's reduced decoding) whose size is still at least the device pixels it covers at that resolution
  along each image axis, rounded up; never more levels than every tile has. Images with masks keep their
  grid, because a /Matte soft mask must match it; inline images and other filters are decoded in full.
  The image's reported size is the decoded one, a reduced and a full decode of one image are cached
  separately, and the list renders at any resolution, those images coarser above the intended one.
  `Rendering.Thumbnail_Resolution` gives the scale `Thumbnail` uses, and `examples/pdf_render` passes its
  DPI. Tests compare reduced decodes pixel for pixel with OpenJPEG's (Pillow `reduce`) and check the
  level choice, the mask rule, the cache and invalid values (P10-05). Extended 2026-12-30 to DCTDecode
  image XObjects of one or three components: decoded at a half, a quarter or an eighth of their size
  (jpeglib's `IDCT_Scaling`, which averages in the inverse transform), the smallest that still covers the
  device pixels, sizes rounded up. Indexed images, colour keys and an /SMask with /Matte need the image's
  own samples and are decoded in full, as are four components, which jpeglib reduces by leaving samples out;
  other masks keep their own grid. Uses of one image that take the same size share a decode.
  `Image_Info.Reduced` tells which images were reduced, so a viewer rebuilds a list for a larger scale only
  when that shows. Tests: the four sizes against the encoder's input, the exceptions and the sharing (P10-05).
- D27 (after phase 16, 2026-12-23, deviates from the plan's §8.1 defaults at the user's decision): the
  default `Operation_Work_Bytes` is 1 GiB (plan: 256 MiB) and `Total_Live_Bytes` 1.5 GiB (plan: 768
  MiB), so that a JPEG 2000 image of the default `Image_Pixels` (32 million) decodes in one tile with up to
  four channels; memory is reserved only as an operation needs it, so other work uses no more than before.
  At the same time JPXDecode's memory is counted completely, which it was not: the copy of the compressed
  data, the decoded samples of the channels used (2 bytes per sample of a channel of at most 16 bits, 4
  above, filled tile by tile through jpeglib's `Decode_Tiles` instead of a whole-image 32-bit buffer) and
  jpeglib's working memory, which jpeglib states exactly beforehand (`Working_Bytes_Needed`, capped by
  what the operation has left) and pdflib reserves in the operation and the session before decoding and
  releases once the tiles are stored. Measured with the scratch files of the D26 measurement under the
  new defaults: a 4096 x 3072 RGB single-tile image needs 147 MiB (lossy) and 164 MiB (lossless) of
  jpeglib working memory, about half of the 64-bit planes before, and decodes even within the plan's
  256 MiB; 6528 x 4896 (32 million pixels) RGB needs about 562 MiB (lossy) and 652 MiB (lossless) per
  operation, and four channels about 870 MiB; a 6528 x 4896 four-component single-tile DeviceCMYK image
  (written by ffmpeg with OpenJPEG 2.5, lossy, six resolution levels) decodes under the defaults in 15.2 s
  with a peak resident size of 769 MB, and its reduced thumbnail decode in 0.04 s (a one-off measurement
  with scratch files, 2026-12-23, not a committed test). Tests: decoding succeeds with exactly the compressed size
  plus the planes plus jpeglib's need as `Operation_Work_Bytes`, and fails with one byte less, for the
  full and a reduced decode; the session total bounds the same way; every reservation is released on
  success and failure (P10-05).
- D28 (after phase 16, 2026-12-23, deviates from the plan's §8.2 ("Malformed structures are not corrected
  by guessing"; no xref reconstruction by scanning), §9.2 (endstream is not searched for), §9.3 (start
  from the latest startxref) and §9.4, and supersedes D6 at the user's decision; it changes D5, D8 and D9
  where repair applies): damaged files are repaired when they open. `Documents.Open_File` and
  `Open_Memory` take `Repair : Boolean := True`; with `Repair => False` opening, stream framing and every
  failure are exactly as before. `Documents.Was_Repaired` is True when a repair was applied while the
  document opened. Every repair is a warning with its own code (`pdf.repair.*`, `docs/ERRORS.md`), and the
  index and page list never change after open, so queries on an open document stay free of locking
  (phase 14). The failure that a repair replaced stays in the open diagnostics as a warning; when repair
  finds nothing usable the original failure is reported unchanged.
  - When the index is rebuilt (only at open): (1) loading the cross-reference data fails with
    `Invalid_Document` (header missing or malformed in the first 1,024 bytes, tail without
    `startxref`/`%%EOF` or with garbage after it, `startxref` not at a table or stream, a malformed
    table, stream, /Prev or /XRefStm, a cycle); never for `Resource_Limit_Exceeded`, `Cancelled`,
    `IO_Error`, `Unsupported_Version`, `Unsupported_Feature`, `Encrypted_Document` or
    `Password_Required`. (2) Loading succeeds but an in-use entry does not point at its object: every
    offset entry is checked by reading at most 64 bytes there for `N G obj` with the expected number and
    generation (one work unit per entry plus one per 256 bytes read); the entries that fail, and those
    beyond the file, are replaced by the scan's entries (or dropped when the scan has no such object),
    objects the table does not list are added, and every consistent entry, free entries and newer
    revisions included, is kept (`xref_reconstructed`, argument 2 = 0). (3) The catalog cannot be resolved
    or is not a /Type /Catalog dictionary: the index is rebuilt by scanning (unless it already was) and,
    when /Root is still unusable, the last scanned /Type /Catalog object is the catalog.
  - The scan (`xref_reconstructed`, argument 1 = objects found, argument 2 = 1): the source is read in
    chunks of at most 64 KiB (never whole), charged one work unit per 256 bytes, and every `N G obj` at a
    token boundary (N at most 10 digits, G at most 5) whose object parses is recorded at its offset; when
    a number occurs more than once the last occurrence in the file wins. The dictionary after each
    `trailer` keyword and the dictionary of each /Type /XRef stream are trailers; the effective trailer
    takes /Root from the last one that has it, and /Info, /ID and /Encrypt, newest (last in the file)
    winning; without a usable /Root the last /Type /Catalog object is the root. The members of every
    scanned /Type /ObjStm stream (generation 0) are added as compressed entries when no scanned direct
    object has their number; this happens after encryption is set up, because object streams are
    encrypted. Object_Count bounds the scanned and the added entries, the operation's work ceiling and
    cancellation polls bound the scan, and an empty or object-free source stays `Invalid_Document`.
    Encrypted files keep working: /Encrypt and /ID come from the scanned trailers.
  - Header after offset 0 (`header_offset_applied`, offset = header position): `%PDF-M.m` starting within
    the first 1,024 bytes gives the version. The cross-reference data is loaded with its offsets as written
    and then with every offset (startxref, table entries, /Prev, /XRefStm) shifted by the header position,
    Acrobat's rule; the first that passes check (2) is used (argument 1 = 1 when shifted). Otherwise the
    index is rebuilt by scanning.
  - Page tree (`page_tree_rebuilt`, argument 1 = pages found, argument 2 = pages given US Letter): when
    the catalog's /Pages is missing or not a page-tree node, or building the tree fails with a structure
    error (not a limit, cancellation or I/O error), the page list is every /Type /Page dictionary among
    the indexed objects in file order (offset order; members of an object stream at their stream's
    offset, in member order), each page once. Resources, MediaBox, CropBox and Rotate are inherited
    through the page's /Parent chain as far as it resolves to dictionaries, else taken from the page
    itself; a page that still has no MediaBox gets [0 0 612 792] (US Letter), counted in argument 2. D8's
    rules hold for the part of the tree used: a /Parent cycle is `Invalid_Document`, a chain longer than
    Page_Tree_Depth is `Resource_Limit_Exceeded`, Page_Count bounds the list. Without any page object
    the page tree failure stands.
  - Stream lengths (`stream_length_repaired`, object = stream, offset = data start, argument 1 = length
    used, argument 2 = declared /Length or -1): only for documents opened with repair. When /Length is
    negative, unresolvable, not an integer, runs beyond the file, or does not lead (after the EOL rules
    of the parser) to `endstream`, the data ends before the EOL (CRLF, LF or CR) that precedes the first
    `endstream` after the data start, searched for at most Encoded_Stream_Bytes ahead and never past the
    end of the input; when the input ends first (a truncated file) the data runs to its end. Such a
    stream may lack `endobj`. A stream longer than Encoded_Stream_Bytes is `Resource_Limit_Exceeded` as
    before. The repair flag travels in the document's resolver state, not in a global.
  - Truncated or corrupt Flate and LZW data (`stream_truncated_kept`, object = stream, offset = position
    in the encoded data, argument 1 = bytes kept), in Best_Effort builds only and independent of
    `Repair`: the bytes decoded before the error are kept (whole predictor rows). A page content stream
    is interpreted up to the end of its last complete operator (before any inline image that the cut
    reaches); open q, BT, path and marked-content state is then closed as at the end of the page. An
    image XObject's missing rows are zero samples. The build is `Incomplete_Rendering`, the list not
    complete, and a partial image is not stored in the shared image cache. Form XObjects, Type3 glyph
    procedures, fonts and every other resource fail as before, and Strict builds fail exactly as before.
  - Tests D28-01 to D28-10 use eighteen damaged fixtures from `tools/generate_fixtures`
    (`tests/fixtures/MANIFEST.md` records what MuPDF 1.23.10 and Poppler 24.02 make of each). The phase 4
    and 5 tests and P15-02's directed cases open their damaged files with `Repair => False`, so they keep
    their meaning; P04-02, P04-05 and P05-02 also assert the outcome with repair.
- D29 (after phase 16, 2026-12-24, extends the plan's shading row and adds a limit to §8.1): shading types 1
  (function-based) and 4–7 (meshes) are implemented, for `sh` and for shading patterns in fill and stroke.
  - Type 1: Domain (default [0 1 0 1], ordered), Matrix (default identity; singular is `Pattern_Invalid`) and
    a Function of two inputs, one with as many outputs as the colour space has components or that many
    one-output functions; type 0 and type 4 (D66) functions take two inputs. The
    colour is evaluated at pixel centres through the inverse of Matrix; nothing is painted outside Domain.
    With more than one sample per pixel the coverage is that of the Domain's parallelogram in device space
    on the ordinary sample grid (the scan converter's half-open rule), and a pixel whose centre lies
    outside Domain but some of whose samples lie inside takes the colour at its centre with the Domain
    coordinates clamped to Domain; at one sample per pixel the centre decides as before.
  - Types 4–7 are streams; BitsPerCoordinate (1, 2, 4, 8, 12, 16, 24, 32), BitsPerComponent (1, 2, 4, 8,
    12, 16), BitsPerFlag (2, 4, 8; the low two bits are the flag), VerticesPerRow (type 5, at least 2) and
    Decode (4 + 2 per value, exactly) are required and checked (`Pattern_Invalid`). Bit packing: values are
    read high-order bits first, and each vertex (types 4, 5) and each patch (types 6, 7) starts at a byte
    boundary. The references disagree here: Poppler 24.02 aligns each vertex and patch, pdf.js aligns type
    4 vertices only, MuPDF 1.23.10 aligns nothing (checked with scratch files whose records are not whole
    bytes); pdflib follows Poppler, which matches the reading that the data of each vertex or patch is
    padded to a whole byte. Producers writing whole-byte records (all observed) read the same everywhere.
  - With a Function (one input; Indexed is then `Pattern_Invalid`) each vertex carries t, which is
    interpolated and the Function applied per pixel; otherwise one value per component. Indexed without a
    Function: each vertex's index (rounded, clamped to hival) is looked up when read and the base colour is
    interpolated, as pdf.js does; Poppler interpolates the index and looks it up per pixel (bands).
  - Type 4 edge flags: 0 starts a triangle (the next two vertices' flags are not used), 1 continues with
    (vb, vc, new), 2 with (va, vc, new); 3, or 1/2 before any triangle, is damage. Type 5: each pair of
    adjacent rows forms two triangles per cell. Types 6/7: flag 0 reads 12 (16) points and 4 colours,
    flags 1, 2, 3 take the previous patch's edge D2, D3 or D4 and its two colours as the new edge D1 and
    read 8 (12) points and 2 colours; a Coons patch becomes the tensor-product patch of ISO 32000-2
    8.7.4.5.8 (its interior points from the formula there).
  - Rendering: the decoded mesh is stored with the shading in the display list (8 bytes per value,
    reserved in the list's pool; while reading, reserved as operation work). Each paint draws the mesh into
    an RGB buffer of the painted block (bounded by the mesh's device bounds unless Background applies,
    reserved as work) at pixel centres, triangles in stream order, later over earlier, values interpolated
    barycentrically (centres on an edge belong to both triangles; the later wins); then each pixel is
    composited once through the existing clip, coverage, soft mask, alpha and blend path, Background
    filling the rest in patterns as for the other types, never for `sh`.
  - Mesh edges are antialiased on the render's sample grid (1, 4, 16 or 64 samples at the global positions
    of `Pdflib.Internal.Scan`). Each triangle also reports the samples it covers: per sample row the span
    between its edges' crossings, ends included, each crossing computed from the edge's end points in a
    fixed order (lower y, then lower x, first), so the two triangles sharing an edge compute the same
    crossing, a sample on it is covered by both and shared edges leave no seam; with BBox each covered
    sample is also tested against it. The buffer keeps their union per pixel. A pixel's colour is that of the last
    triangle covering its centre, exactly as without antialiasing; a pixel whose centre no triangle covers
    but some of whose samples one does takes the colour of the last such triangle at the centre with the
    barycentric weights clamped (negative weights set to 0, the rest renormalised), which is deterministic
    and stays within that triangle's colours. The coverage is the share of the painted samples the mesh
    covers; in a pattern with Background the pixel's colour is the mesh colour and Background mixed by that
    share. Two rules keep the interior exactly as before: a pixel whose centre and whose eight neighbours'
    centres are covered is fully covered (an outer edge through a pixel always leaves a neighbour's centre
    outside, so only gaps narrower than about a pixel are closed, as the centre rule already did), and for
    patches the samples inside each patch's outline are added to every coloured pixel: the four boundary
    curves flattened at parameters k / N, N fixed by each curve's own control points (at most 0.02 device
    pixel of error, at most 1,024 steps, counted against Path_Segments) and the terms summed in an order
    reversal keeps, so a curve shared by two patches gives both the same points, scan converted together
    (nonzero), BBox tested per added sample. Inside a patch the grid below leaves no cracks; the outline
    closes those between two patches sharing a curve, whose grids differ along it (each patch's count
    along the curve comes from the whole patch, so the two chord sets differ and leave slivers on the
    curve's either side, inside one of the two outlines). Evaluating shared curves at a common resolution
    instead would need each patch's boundary row stitched to its own grid (the counts differ), which the
    outline makes unnecessary. The buffer has a ring of one pixel around the painted
    block so tiles equal whole renders, and the sample buffer (8 bytes a pixel) and the outline mask are
    reserved as operation work like the colour buffer; the sample work is charged (Grid units per pixel
    a triangle touches). At one sample per
    pixel all of this reduces to the centre rule. AntiAlias is ignored (it is a hint, and MuPDF 1.23.10 and
    Poppler 24.02 ignore it too; both draw mesh edges aliased, at pixel centres).
    Patches are transformed to device space and drawn as a uniform grid of N_u x N_v cells in (u, v),
    one count per direction and patch, each cell as two triangles of its corners ((u0, v0), (u1, v0),
    (u1, v1), then (u0, v0), (u1, v1), (u0, v1)). Each grid point is evaluated once (its four Bernstein
    weights from the integers k and N, the row's u-control points first, then the point) and shared by
    the cells around it, so neighbouring cells have bit-identical shared edges and, with the canonical
    crossings above, the cells tile the patch's (u, v) domain without T-junctions in device space, folds
    included (the adaptive subdivision used before split neighbouring pieces to different depths; the
    T-junctions it left showed as white pixel centres at one sample per pixel and, inside folds, as
    lines of the lower sheet's colour). The counts keep the old criteria everywhere: with D_u and D_v
    the largest second differences of the control net along u and v and D_uv its largest mixed
    difference (device pixels), 0.75 D_u / N_u² + 0.75 D_v / N_v² + 2.25 D_uv / (N_u N_v) bounds the
    distance between the surface and the triangles, each term is held to a third of 0.5 pixel, and the
    colour twist of a cell, that of the patch divided by N_u N_v, to 1/255 of each value's Decode range
    (more cells for the twists are shared in proportion to the patch's lengths along u and v); neither
    count exceeds the longest control polygon along its direction in pixels (cells at most a pixel long;
    a patch whose control points span at most a pixel each way is one cell) or 2 ** Curve_Subdivision_Depth.
    A patch whose control points lie outside the block is skipped (one piece); cells outside it are
    not drawn. Painting order: patches in stream order, later over earlier; within a patch the cells in
    order of v, then u, both ascending, later over earlier. ISO 32000-2 8.7.4.5.7: "If more than one point
    (u, v) in parameter space is mapped to the same point in device space, the point selected shall be the
    one with the largest value of v. If multiple points have the same v, the one with the largest value of
    u shall be selected. If one patch overlaps another, the patch that appears later in the data stream
    shall paint over the earlier one." The grid order gives exactly that at cell
    resolution (the depth-first adaptive order did not: a piece split along u first painted its whole
    high-u half over the low-u half, so a fold whose sheets met at different u showed the smaller v).
    The cost stays within measurement noise (user CPU, mean of three runs on a loaded machine, scratch,
    2026-12-24, adaptive then grid): the three-patch Coons file 1.56 / 1.70 s at 600 dpi and 6.08 /
    5.97 s at 1,200 dpi, the tensor patch 1.44 / 1.61 s and the tensor patch with Function 2.15 / 1.73 s
    at 600 dpi. On the Coons file the grid changes two interior pixels by more than 16 at 72 dpi, both to
    the exact surface's colour (solved numerically; MuPDF and Poppler keep the old wrong value there).
  - Limit `Shading_Pieces` (default 4,000,000, maximum 1,000,000,000): mesh triangles drawn and patch
    cells drawn (a skipped patch counts one), per render pass (a tile, or a band of a whole-page render); passing it is
    `Resource_Limit_Exceeded` (`Limit_Exceeded`). The default lets a 2,000 x 1,000 lattice (4 million
    triangles) or thousands of subdivided patches render, while bounding the per-piece overhead
    (setup and culling) independently of the pixel work, which Work_Units already bounds: a 1,400 x 1,400
    lattice (3.9 million triangles, Flate) builds and renders at 72 dpi in 7.8 s within the defaults
    (scratch measurement, 2026-12-24). The criteria above keep typical patches to tens or hundreds of
    pieces (the three-patch test file needs fewer than 50,000 at 72 dpi and renders at 1,200 dpi in 3 s).
  - Damaged data (too short for the next vertex or patch, an incomplete triangle or lattice row, a bad flag,
    a first flag other than 0) is `Pattern_Invalid` (Invalid_Document) in Strict. In Best_Effort the
    complete pieces before the damage are kept, `Pattern_Invalid` is a warning and the build is
    Incomplete_Rendering; truncated Flate or LZW data is kept as D28 describes (`Stream_Truncated_Kept`).
  - Checked against MuPDF 1.23.10 and Poppler 24.02 with scratch files (free-form RGB with flags 0/1/2,
    free-form with Function, lattice in gray and with Function, three Coons patches with flags 0/2/1, a
    tensor patch with colours and one with Function, a function-based shading with a sampled function and
    Matrix, a Coons shading pattern with Background), 200 x 200 at 72 and 150 dpi: the mean largest channel
    difference per pixel is 0.7–3.4 against either reference, the same as between the references
    (1.5–4.3), differences above 16 only along edges (0.2–1.3 % of pixels). At one point of the second
    Coons patch both references are 9 off the exact Coons surface (solved numerically) and pdflib is
    within 1. Tests (P11-02): those cases rebuilt in Ada with expected values from MuPDF where Poppler agrees
    within 4, the Indexed rule, Background, BBox and clip, stream order, tiles equal to the whole render,
    malformed and damaged data in both modes, Shading_Pieces, a folded Coons patch (a flap outside its
    outline) and a folded tensor patch in black without pinholes or crack pixels at 72, 150 and 300 dpi on
    the four sample grids, and the fold order of a sheared patch folded in v and one folded in u against
    the largest parameter solved numerically (MuPDF 1.23.10 gets 383 and 4,108 of those pixels wrong,
    Poppler 24.02 149 and 0, the adaptive order 1,016 and 0).
- D30 (after phase 16, 2026-12-24, at the user's decision, on by default): DeviceCMYK is converted through
  the document's CMYK output intent profile. ISO 32000-2 §14.11.5 lets a document describe its intended
  output device by /OutputIntents; PDF/X and PDF/A use it to give DeviceCMYK its meaning (PDF/A-1 allows
  device CMYK only with such an intent), so treating DeviceCMYK as characterised by that profile is the
  colorimetric reading rather than the naive formula.
  - Selection (`Pdflib.Internal.Output_Intents`): the catalog's /OutputIntents entries in array order (at
    most the first 16), whatever their /S (GTS_PDFX, GTS_PDFA1, ISO_PDFE1 or another); the first whose
    /DestOutputProfile stream reads as a four-channel CMYK profile through the ICCBased reader (D17: lut8,
    lut16 or lutAtoB A2B tags, the Function_Samples ceiling) is used. No subtype is preferred: PDF/A-1
    requires every DestOutputProfile of a file to be the same, and PDF/X plus PDF/A files carry the same
    profile under both subtypes, so order is the simple, predictable rule (MuPDF also takes the first
    intent with a profile, as far as we know; the local MuPDF 1.23.10 build has no ICC support, so this
    was not observed). An entry whose stream declares /N other than 4 is an RGB or gray intent and is
    skipped without a diagnostic, as is one without /N whose profile is not CMYK; entries with only a
    registry name, and /DestOutputProfileRef (an external profile), are never followed. A four-channel
    profile that cannot be used is a warning and the next entry is tried: `Resource_Invalid` (malformed,
    empty, /N 4 over another data space, or a stream that does not decode), `Colour_Space_Unsupported`
    (outside what D17 reads, such as a device link) or `Limit_Exceeded` at warning severity (its tables
    exceed Function_Samples); each names the profile stream's object. A non-array /OutputIntents or a
    non-dictionary entry is an `Object_Malformed` warning. Only cancellation, I/O errors and the
    operation's own limits stop the build; nothing about the intent fails it.
  - Once per document: the first build that uses it reads and parses the profile, charged to that build's
    operation; the selection and its warnings are kept in the document state (a protected object; the
    first reading kept wins when builds race) and later builds reuse it and report the same warnings. A
    build stopped while reading keeps nothing, so the next one reads again. Each display list copies the
    profile into its own function store, charged to its pool as ICCBased profiles are.
  - Scope: DeviceCMYK wherever the fields of a colour space describe it — `k`/`K`, /DeviceCMYK and inline
    /CMYK, the base of Indexed and of an uncoloured-pattern space, the alternate of Separation and
    DeviceN, the device fallback of an ICCBased space whose profile cannot be used (its
    `ICC_Profile_Not_Applied` stays), images (XObject and inline; samples are converted after decoding,
    so the filter does not matter: DCTDecode CMYK and a JPXDecode image without /ColorSpace whose data
    is CMYK take the same path, D30-09), shadings and the initial colour. A DefaultCMYK resource takes precedence (ISO 32000-2
    §8.6.5.6); when it falls back to DeviceCMYK, the intent applies to that. The current rendering intent
    (`ri`, /RI, an image's /Intent) selects the profile's A2B0/A2B1/A2B2 as for ICCBased (D22), and the
    result goes to sRGB like every other profile colour (D17). An ICCBased space whose stream is the
    intent's profile shares the parsed profile.
  - DeviceRGB and DeviceGray are not changed by an RGB or gray intent: pdflib already treats DeviceRGB as
    sRGB and DeviceGray as its neutral, and the usual PDF/A intent is sRGB itself. Poppler 24.02 and
    Ghostscript 10.02 ignore output intents by default (checked locally: both draw the D30 test page with
    their own default CMYK profile), so honouring a CMYK intent is already beyond common practice there;
    reinterpreting device RGB or gray as well would change ordinary sRGB documents for no gain.
  - Quality flags: a colour converted through the intent is colorimetric, so it is not flagged
    `Approximate_Colour`; DeviceCMYK converted naively (no usable intent, or the option off) still is,
    and so are spot colours (D16) and transparency groups whose /CS is DeviceCMYK, which still blend in
    RGB.
  - The option is `Display_Lists.Build`'s `Use_Output_Intent : Boolean := True`, not a field of
    `Rendering.Render_Options`: images are decoded to RGB and profile colours converted when the list is
    built (and decoded images are shared through the document's image cache, whose key now includes
    whether the intent applied), so the choice has to be made there for every kind of colour to follow
    it. With the intent applied, the list's colours are DeviceRGB (like ICCBased colour); with
    `Use_Output_Intent => False` DeviceCMYK stays DeviceCMYK and the renderer converts it naively, as
    before. `Search` builds without it (colour does not affect text).
  - Page-level intents (PDF 2.0). ISO 32000-2 Table 31 gives a page object an optional /OutputIntents:
    "(Optional; PDF 2.0) An array of output intent dictionaries that shall specify the colour
    characteristics of output devices on which this page might be rendered (see 14.11.5, "Output
    intents")". Table 31 marks only Resources, MediaBox, CropBox and Rotate inheritable, so the key is
    read from the page dictionary itself, never from the page tree. A page's output intents take
    precedence over the document's for that page; §14.11.5 says: "If a PDF processor chooses to respect
    output intents, then when processing a page that has an associated (page-level) output intent, that
    page-level output intent shall be used" (checked against the PDF Association's sponsored edition of
    ISO 32000-2:2020). The page's array is examined
    with the catalog's rule (array order, at most 16, the same skips and warnings); when it gives a
    usable CMYK profile, that profile converts DeviceCMYK for everything drawn on the page — its
    content, forms, patterns, transparency groups, soft masks, Type 3 glyphs and annotation
    appearances. When the page has the key but no usable four-channel profile (only RGB or gray
    intents, an empty array, a non-array, or only unusable profiles, each warned as above), the
    catalog's selection applies: the precedence is between descriptions of the output device, and a
    page that gives DeviceCMYK no characterisation (or a broken one) leaves the document's as the best
    description of that device for its CMYK, while naive conversion would discard a usable, declared
    profile.
  - Caching. The catalog's selection is kept as before. The cache also keeps what each profile stream
    read as (usable profile, or the warning it produced), keyed by the stream's object reference, for
    at most 8 streams per document (`Output_Intents.Max_Profiles`); each kept entry is bounded by
    Function_Samples, as the catalog's profile is, and is charged, like it, to the build that first
    read it. Pages sharing a profile stream (directly or through different intent dictionaries)
    therefore decode and parse it once per document; warnings are re-issued by each build. A stream
    past the bound is not kept: every build that uses it reads it again, charged to that build's
    operation, so a file with thousands of distinct profiles costs per-build work but no document
    memory. Decoded images are shared across pages through the document's image cache; its key
    includes the profile stream that converted DeviceCMYK (`Image_Cache.Key.Intent_Profile`), so an
    image drawn on pages with different intents is decoded for each, and pages with the same profile
    share one decode. A profile stream without an object number cannot be told apart, so images
    converted through it are not shared.
  - Reference: for `ICC_Builder.CMYK_Press` (a press-like lut16 profile built by the tests) pdflib's
    sRGB values equal LittleCMS 2.14 (`transicc -i profile -o *sRGB`, and Poppler 24.02's `pdftoppm
    -defaultcmykprofile`) within one level at grid corners, along edges and on face diagonals, for
    relative colorimetric and perceptual. Inside a cell they differ by up to about 6 levels where the
    grid is not linear, because pdflib interpolates the 4-D table multilinearly and LittleCMS
    tetrahedrally (ICC.1 does not fix the method); the tests check only points where both agree.
  - Tests D30-01 to D30-09 (`Pdflib.Testing.Test_Output_Intents`): selection, the option, RGB and gray
    intents, fallbacks with each warning, DefaultCMYK precedence, rendering intents, images, inline
    images, Indexed, Separation, shadings and patterns, and reading once per document (01–05); a page's
    intent over the catalog's, for forms, tiling patterns and annotation appearances, and not inherited
    from the page tree (06); the page-to-catalog fallback and its warnings (07); an image shared by
    pages with different intents decoded apart, one decode and one parse for a shared profile, and the
    Max_Profiles bound with ten distinct page profiles (08); a DCTDecode CMYK image and a hand-written
    JPEG 2000 codestream with four components and no /ColorSpace (09). They fail when the intent is not
    passed to the build, when the page's /OutputIntents are ignored, when the image key leaves out the
    profile, or when profile streams are not kept.
- D31 (after phase 16, 2026-12-24, implements the plan's §13 "explicit configured caller-owned trusted
  substitution provider" for non-embedded CID fonts, at the user's decision on the API): CID fonts
  (CIDFontType0 and CIDFontType2) without an embedded program are drawn with font files the caller names.
  `Documents.Set_CJK_Font (Item, Collection, Style, Path, Result, Face_Index => 0)` takes
  `CJK_Collection` (Japan1, GB1, CNS1, Korea1) and `CJK_Style` (Sans, Serif); `Face_Index` follows
  `Result` like the other defaulted parameters of `Pdflib.Documents`. Path "" clears a role. At set time
  only the file's existence as a regular file and its face count (the 12-byte header, through textrender's
  `Face_Count`) are checked: a missing file, a directory, a file that is no TrueType/OpenType/collection
  header or a face index past its faces is `Invalid_Argument`; the closed document `Invalid_State`. The
  font itself is read when a page first uses it, from the caller's path only, bounded by `Font_Bytes` (a
  larger file is `Resource_Limit_Exceeded`) and reserved as operation work (the file's bytes while it is
  loaded and textrender's copy for the font's lifetime). A file that cannot be opened or read as a font
  then is a `font_unsupported` warning and the font is treated as without a substitute.
  - Collection: CIDSystemInfo Registry (Adobe) with Ordering Japan1, GB1, CNS1 or Korea1, which nothing
    else overrides. A font of another registry or ordering (Adobe-Identity, or Adobe with another
    ordering) is substituted only when it has a /ToUnicode map, with the collection the first of these
    rules names for which a font of either style is set (a rule whose collection has no font set does
    not decide, and the next one is asked):
    1. Its names: the CIDFont's /BaseFont, the descriptor's /FontName, the Type0 font's /BaseFont, each
       without a subset prefix, against a fixed table of well-known family names
       (`Font_Substitutes.Name_Collection`), token by token. The name (its first 255 characters) is split
       into at most 64 tokens: runs of ASCII letters and digits, every other character (space, hyphen,
       underscore, comma, plus, non-ASCII...) separating them, and a token also ending between a
       lowercase and an uppercase letter, between a letter and a digit, and before the last capital of a
       run of capitals that a lowercase letter follows (MS|Mincho, Koz|Min|Pr|6|N, IP|Aex|Gothic). Most
       entries ("words") match when a run of consecutive tokens, lowercased and joined, spells the entry
       exactly, so multi-word families match written apart or run together ("MS Mincho", "MS-Mincho",
       "MSMincho"; "Microsoft YaHei", "MicrosoftYaHei") while a family inside a longer word matches
       nothing (Osakana, MicrojapanXYZ, Samsung, Booksong, Kaiser, Heidelberg, Mingus, RGBGothic). Words:
       Japan1 msmincho, mspmincho, msgothic, mspgothic, msuigothic, meiryo, yugothic, yumincho, hiragino,
       kozuka, heiseimin, heiseikakugo, osaka, ryumin, gothicbbb, japan, koz, ipaex; GB1 simsun, nsimsun,
       simhei, kaiti, stkaiti, fangsong, stfangsong, yahei, stsong, stheiti, stxihei, dengxian, gb; CNS1
       mingliu, pmingliu, dfkai, jhenghei, big5, msung, mhei; Korea1 batang, gulim, dotum, gungsuh,
       malgun, myungjo, myeongjo, nanum, ks; then the generic design names song, heiti, hei, kai (GB1)
       and ming (CNS1). Two "head" entries match, case-sensitively, a token of capitals only that is the
       entry itself, or begins with it, has at most two more capitals and is followed directly by another
       token beginning with a capital: IPA (Japan1: IPAPGothic, IPA Mincho) and HY (Korea1: HYSMyeongJo,
       HYGoThic, HY Gothic), while HYUNDAI, HYUNDAI-Sans, HYUNDAIMotor and IPANEMA match nothing. The table is in that
       order and the first match decides (SimHei is GB1
       before the generic hei; MHei and JhengHei CNS1 likewise).
    2. The script of its text: the /ToUnicode values (one code unit each; every code of a bfrange
       counted; the first 4,096 entries and listed destinations read): more Hangul (Jamo, compatibility
       Jamo, syllables, halfwidth) than kana is Korea1; else any kana (Hiragana, Katakana without the
       middle dot and prolonged sound mark, the phonetic extensions, halfwidth Katakana) is Japan1. Han
       alone decides nothing.
    3. The language in effect where the string is shown. A /Lang is a text string (PDFDocEncoding,
       UTF-16BE with its byte order mark, every code unit ASCII, or UTF-8 with its byte order mark; its
       first 64 characters read) taken as a BCP 47 tag ignoring case, subtags separated by '-' or '_'
       (`Font_Substitutes.Language_Of`): ja/jpn Japan1; ko/kor Korea1; zh/zho/chi by a script subtag
       (Hans GB1, Hant CNS1), else a region (CN, SG GB1; TW, HK, MO CNS1), else GB1; subtags after x, u or
       t are not read. The language in effect is that of the innermost open marked-content sequence, else
       the catalog's /Lang (read once per page build when a CJK font is set). A BDC whose properties (an
       inline dictionary or a /Properties resource; any tag, Span or not) have a /Lang text string sets
       the language until its EMC, the enclosing one returning after it; a /Lang that is no string, or a
       UTF-16 string of odd length or with a code unit past ASCII, is ignored (the enclosing language
       stays); a valid tag of another language (en) is in effect and decides nothing. BMC, and BDC
       without /Lang, keep the enclosing language. Marked content is bounded by the profile's
       `Marked_Content_Depth` as before; a form XObject continues its caller's sequences; a pattern cell
       or Type 3 glyph procedure, compiled where it is defined, has the catalog's language. A sequence in
       the structure hierarchy takes its structure element's language, as ISO 32000-2 14.9.2.3 orders it
       ("If a structure element does not have a Lang entry, the element shall inherit its language from
       any parent element that has one"; the structure element's language "shall take precedence" over
       enclosing non-structured content): a BDC whose /MCID has an element in the /StructParents entry
       of the page (or, inside a form XObject, of the form) in the catalog's /StructTreeRoot /ParentTree
       takes the /Lang of that element, else of the nearest ancestor along /P that has a valid one,
       over the enclosing span's; the sequence's own /Lang, more specific, applies over both. The walk
       stops at the structure tree root, at a node that is no dictionary and after 256 elements (so a /P
       cycle ends), and an element without a language leaves the enclosing one. The parent tree is read
       once per page build, only when a CJK font is set, against `Navigation_Entries`; a malformed one is
       ignored with an `object_malformed` warning. A form XObject or an annotation that is itself one
       content item (its /StructParent names the element directly in the parent tree) takes that
       element's language the same way, over the enclosing span's, for all its content; a sequence
       inside it with its own /Lang or /MCID still decides for itself, and the enclosing language
       returns after it. A language escape in /ActualText, /Alt or /E (ISO 32000-2 7.9.2.2.2, 14.9.4)
       gives the language of that replacement text, not of the glyphs it replaces (14.9.2.2: "of the
       text in" the string), so it does not choose a collection; it is removed from extracted text in
       UTF-16BE and UTF-8 strings alike.
       The choice is made per text-showing operation, not per font resource: a font whose collection
       rules 1 and 2 did not decide is loaded, the first time it is shown under each language of a
       different collection (or, in vertical writing, CNS1 of Hong Kong or not), as a separate font of
       the page build (`Fonts.Language_Key`), so one resource shown in a Japanese and a Chinese span draws
       each with its own collection's font. Each such load counts against `Font_Count`
       (`Resource_Limit_Exceeded` past it) and reads the substitute file again (bounded by `Font_Bytes`).
    4. The first collection with a font in the order Japan1, GB1, CNS1, Korea1.
  - Style: Serif when the FontDescriptor's /Flags has the Serif bit (2), or the CIDFont's /BaseFont
    (without a subset prefix), split into tokens as for rule 1, spells one of mincho, min, ryumin, ming,
    song, songti, sung, simsun, batang, myungjo, myeongjo or serif with a run of whole tokens
    (`Font_Substitutes.Name_Serif`: MS-Mincho, KozMinPr6N, HeiseiMin, STSong, STSongti-SC, NSimSun,
    PMingLiU, HYSMyeongJo, NotoSerifCJKjp; not Booksong, Mingus, Minion, Batangas or Seriffic); else Sans. A missing
    Serif font falls
    back to the collection's Sans font; a missing Sans font does not fall back to Serif. Without a font the
    behaviour is as before: `font_unsupported`, Unsupported_Feature (Strict) or omitted with
    Incomplete_Rendering (Best_Effort); text is placed and extracted either way.
  - Glyph: the substitute's Unicode cmap (textrender's `Glyph_Index_Of`) at, in order, the CID's value in
    the bundled Adobe-<Ordering>-UCS2 map (canonical for the collection: a CID names a glyph shape, while
    /ToUnicode states the text's meaning and may map several CIDs, vertical forms or ligatures to the same
    text), else the code's /ToUnicode value, else the code itself for the predefined Uni...-UCS2/UTF16
    encodings; only values of one scalar are looked up. A CID none of them gives a glyph for is
    `glyph_missing`, as for embedded programs. Text extraction is unchanged by substitution (the order of
    `docs/PDF_SUBSET.md`: /ToUnicode first).
  - Metrics: glyphs are placed by the PDF's W/DW and W2/DW2 as for every font, and each glyph's outline is
    stretched horizontally by the PDF width over the substitute's advance (when both are positive), so a
    substitute with other proportions keeps the PDF's layout (MuPDF does the same). Vertical writing
    (a CMap of WMode 1) draws the substitute's vertical form of each glyph, as MuPDF and Poppler do:
    textrender's `Vertical_Glyph`, the GSUB single substitutions of the `vrt2` feature, and of `vert` for a
    glyph `vrt2` leaves alone (the OpenType
    language system of the substitute's collection: JAN for Japan1, ZHS for GB1, ZHT for CNS1 or ZHH when the
    language in effect is CNS1 of Hong Kong or Macao (zh-HK, zh-MO, zh-Hant-HK), KOR for Korea1, its records
    in the DFLT script, else in every script, a required feature counting; when no record of that tag
    names either feature, the DFLT script's default language system, else every script's; lookup type 1
    also behind Extension lookups; nothing else of GSUB), so brackets, 、 and 。, small kana and ー take
    their vertical shapes; the glyph is placed upright at the W2/DW2 position vector as before and
    stretched by the PDF width over the vertical form's advance. A substitute without such
    substitutions draws the horizontal form. Bold (ForceBold, /FontWeight, ",Bold" names) and italic
    are drawn in the substitute's own weight and design: no synthetic emboldening or slant (the
    standard-14 path chooses bold files instead, and a CJK role has one file per style).
  - Each substitution is reported with `font_substituted_note` and the `Font_Substituted` quality flag.
    An embedded program is never replaced. pdflib ships no CJK font; tests build a small TrueType font
    and a two-face collection in memory and write them as test artifacts (D31-01 to D31-08; D31-05
    vertical forms through a GSUB `vert` substitution, D31-06 the collection rules of other orderings and
    token-aware names, D31-07 marked-content /Lang, D31-08 the OpenType language systems).
    Verified
    locally (not a committed test) with the Noto Sans/Serif CJK collections against MuPDF 1.23.10 and
    Poppler 24.02 on a page of non-embedded Japan1, GB1, CNS1 and Korea1 fonts (UniJIS/UniGB/UniCNS/UniKS
    -UCS2-H and UniJIS-UCS2-V): glyph positions agree; pdflib chooses Serif for HeiseiMin, STSong and
    MSung where Poppler draws every line in its fontconfig default (Sans) and MuPDF in its built-in Serif.
    Vertical forms verified the same way (Noto Sans CJK JP, UniJIS-UCS2-V, 「日本語、テスト。（あ）ー」 at
    24 pt, 144 dpi): brackets, 、, 。 and ー take the same vertical shapes and places as in MuPDF 1.23.10
    and Poppler 24.02 (920 pixels differ from Poppler's render at 25 % fuzz, antialiasing at glyph
    edges; 2,454 before vertical forms). The language systems were checked locally against HarfBuzz
    8.3.0 (its shaper called directly, top-to-bottom, `locl` off): for 30 punctuation and kana characters
    in all five faces of Noto Sans CJK and Noto Serif CJK, under JAN, KOR, ZHS, ZHT, ZHH and the default,
    textrender's `Vertical_Glyph` gives HarfBuzz's glyph in all 900 cases per family, with the run's
    script set to Han (Hangul for KOR) as in running text. (Left to guess the script of a lone
    punctuation mark, HarfBuzz takes Common, misses the KOR and ZHS records and differs in 52.) Some
    faces have a form only in `vert`, which their `vrt2` leaves alone (the fullwidth colon in the JP
    face; colon, semicolon, ! and ? in the KR face; the opening quotes in the HK face); `vrt2`
    alone, as Poppler 24.02 and MuPDF 1.23.10 read it, drew those upright. A vertical Japan1 page
    (UniJIS-UTF16-V, 日本語、。！？「」 at 24 pt, 144 dpi) drawn with Noto Sans CJK JP matches Poppler
    (mean difference 0.5 of 255, 265 pixels over 64 at glyph edges); with a fullwidth colon, pdflib
    draws the vertical colon where Poppler and MuPDF draw it upright.
- D32 (after phase 16, 2026-12-24, at the user's decision, on by default): the non-separable blend modes and
  the transfer functions of the graphics state are simulated; before, both were `Unsupported_Feature` in
  Strict and made Best_Effort lists incomplete.
  - Blend modes (ISO 32000-2 §11.3.5.3, Table 135): /BM Hue, Saturation, Color and Luminosity
    (`Display_Commands.Blend_Mode` gains `Hue`, `Saturation`, `Color`, `Luminosity`), computed with Lum,
    SetLum, ClipColor, Sat and SetSat exactly as defined there (ClipColor takes n and x on entry; SetSat ties
    keep component order, which does not change the result) on the straight RGB backdrop and source, the
    whole colour at once, inside the general compositing formula of §11.3.6 like the separable modes, for
    fills, strokes, text, images, shadings, groups composited at Do and knockout groups. pdflib composites
    in RGB: an RGB group blends as the clause says; gray groups blend in RGB, which the clause prescribes
    (convert to RGB, blend, convert back); CMYK and ICC groups are already approximated in RGB
    (`Approximate_Colour`), so the clause's CMYK rule (complemented C, M, Y; K from the backdrop, or from
    the source for Luminosity) is not applied. In a /BM array the first name pdflib recognises is used
    (§11.3.5, Table 57), now including these four; a name it does not know is skipped, and an array of
    only unknown names is `Unsupported_Feature` (Strict) as before.
  - Transfer functions (§10.5, Table 57): /TR and /TR2 set the current transfer function; when both are in
    one dictionary TR2 is used and TR ignored. The value is a function, an array of four functions (an
    element may also be /Identity), /Identity or /Default; /Default (TR2's "in effect at the start of the
    page") is the identity, pdflib's device default, and pdflib also accepts it in TR as before. Functions
    are read through `Pdflib.Internal.Functions` with exactly one input and one output (type 4 since
    D66). pdflib's output device is RGB, so a single function applies to red, green
    and blue and an array's first three to red, green and blue; the fourth (gray) is parsed and checked
    but not used, an RGB device having no gray component (§10.5: "An RGB device shall use the first
    three"). The transfer is applied in the output device's space: after compositing and after conversion
    to the caller's output profile (`Render_Options.Output`) when one is set, to the straight colour of
    each pixel, and it is the graphics state's, saved and restored by q/Q. Each function set is sampled at
    1,025 evenly spaced inputs when the page is compiled (reserved, 12 KiB per set, sets of the same
    parsed functions stored once) and interpolated linearly, well within 8-bit accuracy except across a
    discontinuity, which is smoothed over 1/1024 of the input range. Soft masks keep their own /TR (§11.6.5.1).
  - Transparency (§11.7.5.2): the transfer at a pixel is that of the topmost elementary object (fill,
    stroke, glyph, image, shading, painted with a pattern too) painted there, if that object is fully
    opaque: alpha 1 (CA for strokes, ca otherwise), blend mode Normal, no soft mask, no image /SMask, and
    every enclosing transparency group composited with alpha 1, Normal and no soft mask. Elsewhere, under a
    topmost object that is not fully opaque and where nothing is painted, the page default (the identity)
    applies. Groups, soft-mask groups and the objects inside a tiling pattern cell do not decide it: a cell
    takes the transfer of the object painted with the pattern, and that object is fully opaque only when
    every object of the cell is too (the clause's additional rule for a tiling pattern as the current
    colour): each fill, stroke, shading and image of the cell program with alpha 1, Normal and no soft
    mask, no image with an /SMask, every group of the cell composited so, and every tiling pattern the
    cell paints with likewise opaque. The compiler records this as `Display_Data.Pattern.Opaque` when
    it compiles the cell; an object of the cell counts even where it paints nothing. Shading patterns
    have no cell and are opaque. An object's shape counts at every pixel of
    nonzero coverage. Annotation appearances are page content for this. The renderer keeps one set
    identifier per pixel of a band (4 bytes per pixel, reserved with the band) only for pages that set a
    transfer; tiles equal whole renders. `Display_Commands.Command` gains `Transfer` (0: identity).
  - Failures: a value of another type, an array not of four, or a function with another number of inputs
    or outputs is `Function_Invalid` with `Invalid_Document` in both modes, like other malformed ExtGState
    entries; one whose stream needs an unknown filter is `Unsupported_Feature` in Strict, and in
    Best_Effort a warning of the same code that keeps the identity and makes the list incomplete
    (`Incomplete_Rendering`).
  - Tests (`D32` in the names, `Test_Transparency`): each non-separable mode against vectors computed by
    hand from the formulas (opaque, source alpha 0.5, backdrop alpha 0.5, over nothing), ClipColor with
    x > 1 and n < 0, grey backdrops, SetSat ties, groups (non-isolated, isolated, composited at Do,
    knockout) and the BM array; transfer with one function, an array of four, Identity in the array, TR2
    over TR in either key order, TR2 /Default, /Identity and /Default after a transfer, q/Q, an indirect
    function shared by a function and an array, Type 0, 2 and 3 functions, an image, an axial shading, the
    opacity rule (translucent object, blend mode, topmost object, translucent cover, opaque and translucent
    group, soft mask, image SMask), an output profile, tiles, and the invalid cases in Strict and
    Best_Effort; a tiling pattern under a transfer whose cell is opaque (one object, several, an image)
    and whose cell holds a translucent fill, a translucent stroke, a translucent object painting nothing,
    Multiply or an image with an /SMask, and that cell without a transfer.
  - Compared (not committed tests) at 72 dpi with Ghostscript 10.02.1 (ppmraw), MuPDF 1.23.10 and
    Poppler 24.02: a page of the four modes over eight backdrop and source pairs, including every ClipColor
    case above, plus a group composited with each mode: pdflib, Ghostscript, MuPDF and Poppler agree
    within 1 of 255 in all 36 cells. A page of transfer functions (single, x², an array of four, TR2 over
    TR, TR2 /Default, three colours each; an image, an axial shading): Ghostscript (default options; it
    applies TR and TR2 to raster output) agrees within 1 in every opaque cell. Where a translucent object
    covers an opaque one painted under a transfer, Ghostscript applies the transfer to the composite
    (102 63 25) and pdflib follows §11.7.5.2 (the default: 26 64 102); for a translucent object under a
    transfer, Ghostscript and pdflib both use the default. MuPDF 1.23.10 ignores TR and TR2 entirely.
    Poppler applies the transfer also to translucent objects (229 191 153 where the clause gives 153 191
    230).
- D33 (after phase 16, 2026-12-24, at the user's decisions: ink plates, on by default): overprint is
  simulated. Until now /OP or /op true was Unsupported_Feature (Strict) or Unsupported_Visible_Content
  (Best_Effort), because the RGB renderer could only knock out.
  - Graphics state (ISO 32000-2 8.4.5 Table 57, 8.6.7): /OP sets the stroking overprint parameter and,
    when the same dictionary has no /op, the nonstroking one too; /op sets the nonstroking one (fills,
    text fills, images, shadings); /OPM 1 is the nonzero overprint mode. A tint is zero when the value in
    the file is 0.0 (before any conversion, 8.6.7). Nonzero mode applies to fills, strokes, text and
    stencil masks in DeviceCMYK given directly (`k`/`K`, /DeviceCMYK, DeviceCMYK under a CMYK output
    intent); not to images or shadings (8.6.7), not to Indexed over DeviceCMYK (Table 146: "specified
    directly"), not to ICCBased CMYK: 8.6.5.7 extends it to CIE-based spaces that a processor converts
    implicitly to the device space, which pdflib never does, so ICCBased CMYK values are put on the
    process plates as given but every one of them is painted. (Ghostscript 10.02 left the backdrop
    unchanged for index 0 of an Indexed DeviceCMYK space whose entry is magenta 0.5, as if the index were
    the tint; MuPDF 1.23.10 and pdflib paint the magenta and erase the cyan.)
  - Colorants (8.6.6.4, 8.6.6.5, 11.7.3): every colour space a list resolves records, per tint
    component, the plate it marks: Cyan, Magenta, Yellow and Black are the process plates; /All marks
    every plate in use; /None marks nothing (and still never paints, as before); any other name is a spot
    colorant. The first 32 distinct spot names of a display list get a plate each
    (`Functions.Max_Spots`, in the list's function store; eight before the follow-up of D33-11) with an
    appearance: the colour of that tint
    alone, every other component 0, through the space's tint transform and alternate, sampled at 256 tints
    (as the renderer shows it in sRGB; a second definition of a name does not replace the first). A
    colour with a spot colorant beyond the 32nd is painted as the process colour its alternate gives,
    with `Approximate_Colour` (the user asked for a reasonable, documented rule; dropping such pages to
    knockout would also lose the overprint of everything else on them). The limit is a constant, not a
    `Limits` field: what a spot plate costs is bounded by the existing limits, its appearance 4 KiB
    charged to the list's pool and every three plates one more pass over the list, each charged against
    `Work_Bytes` like the first; the two plate buffers do not grow with the plates. 32 spots make 36
    plates in 12 passes (Ghostscript 10.02.1 simulates 28 spots, below).
  - Paint (11.7.4.5 Table 146): the compiler gives each painting command an ink (`Command.Ink`, an
    identifier into the list's inks; 0 for the default, so lists without overprint or spots store none):
    the tints it puts on each plate and the plates it keeps. Without overprint every plate is painted,
    unspecified ones with tint 0. With overprint: a process colour space (DeviceGray, DeviceRGB,
    DeviceCMYK, calibrated, ICCBased, Lab, Indexed, patterns; images and shadings in such spaces) paints the process
    plates and keeps the spot plates; in nonzero mode DeviceCMYK also keeps the process plates whose tint
    is 0; Separation and DeviceN paint their named plates and keep every other one. Process tints of
    DeviceCMYK and ICCBased CMYK are kept as given, also when an output intent or profile converted the
    colour for the RGB path; DeviceGray is black 1 - g and DeviceRGB the complements without black
    generation (10.4.2 leaves BG and UCR to the device; without it, naive conversion gives back exactly
    the RGB colour, so overprinting one object does not shift the rest of the page).
  - Images (8.9.5, 11.7.4.3 NOTE 2, Table 146): an image whose space, or the base of its Indexed space, is
    DeviceCMYK (also ICCBased CMYK and DeviceCMYK under an output intent), or Separation or DeviceN with a
    plate for every colorant, puts the values of its pixels on the plates (`Command.Ink` with `Sampled` and
    the plate of each component): C, M, Y and K on the process plates, tints on their colorants' plates
    (process names on theirs, /All on every plate in use, /None on none), taken after Decode, the Indexed
    lookup and the SMask /Matte from an 8-bit plane of the components sampled like the RGB plane (nearest,
    or bilinear under /Interpolate), with the image's Mask, SMask or colour key as on the RGB path. The
    nonzero overprint mode does not apply (8.6.7; Table 146: DeviceCMYK "not in a sampled image"): with
    op true an image paints every plate one of its components names and keeps the others (for DeviceCMYK
    the spot plates), with op false it paints every plate. DCTDecode samples take the same path, so an
    Adobe-inverted CMYK JPEG comes out as on the RGB path, right when its Decode inverts it. The plane
    costs N bytes per pixel, so it is kept only where it is needed: the compiler first decodes as before
    and records the colorants of such an image (spot colorants by name, registering their plates); when
    the finished list overprints (`Snapshot.Overprint`) and drew such an image (`Snapshot.Wants_Tints`),
    `Display_Lists.Build` compiles the page once more with `Images.Load` keeping the planes and the
    appearances of the images' spot colorants (a colorant first seen in an image shows as its space's
    tint transform gives it). `Image_Cache.Key.Tints` keeps the two decodes of an image apart. Should the
    second compilation fail on a limit, the first list is kept (its images as below); a cancellation
    cancels the build.
  - Shadings (8.7.4.5, Table 146): a shading whose space is DeviceCMYK (also ICCBased CMYK, DeviceCMYK
    under an output intent and the base of an Indexed mesh), or Separation or DeviceN with a plate for
    every colorant, puts its colour values on the plates like such an image, wherever the renderer
    evaluates its colour (`Shadings.Colour_At` and `Rasterize` with a `Colour_Spaces.Plates.Plate_View`:
    the function's output, or the mesh's interpolated values, before the tint transform and any profile):
    types 1 to 7, painted by `sh` or as a shading pattern for fills, strokes and text, its /Background
    (kept as values too) included. The plates the shading's components do not name are kept when
    overprinting, painted with tint 0 otherwise; nonzero mode does not apply (8.6.7). The compiler gives
    `sh` and paints in a shading pattern the shading's ink (`Command.Ink`, `Sampled`), so no second
    compilation is needed.
  - Which pages: a list whose inks keep at least one plate (`Display_Data.Snapshot.Overprint`) is
    rendered on plates when `Render_Options.Simulate_Overprint` is True (the default); every other list,
    and every list with the option False, takes the RGB path, unchanged in pixels and cost. Overprint
    without effect, such as OPM 0 DeviceCMYK on a page without spot colorants, keeps no plate. With the
    option False the result is the knockout of earlier releases, now without an Unsupported report: the
    compiler no longer reports OP/op, and the choice is the caller's.
  - Compositing (11.3, 11.7.4.3): plates hold additive values (1 - tint), so the ordinary compositing
    formulas, groups, knockout and backdrop removal apply per plate, and only one shape and opacity are
    kept per pixel (11.7.3). The renderer runs the display list once per three plates (two passes for
    CMYK and up to two spots, at most twelve: `Render_Engine.Max_Passes`), each pass the same engine with the plate values in place of
    red, green and blue, into two accounted buffers of 16 bytes per pixel (reserved before allocation;
    work charged per pass). The compatible overprint blend mode: B (Cb, Cs) = Cb on a kept plate, and the
    unspecified source value there is 1 (11.7.3). Under a blend mode other than Normal the object is
    treated as alone in a non-isolated, non-knockout group composited with that mode (11.7.4.3): for a
    kept plate the group's colour after backdrop removal, Cn + (Cn - Cb) (Ab / As - Ab) with Cn = (Ab Cb +
    As (1 - Ab)) / (Ab + As - Ab As), is blended with the mode; painted plates blend their source as
    usual. Spot plates take Normal under Difference and Exclusion, the modes that are not
    white-preserving, and under the non-separable modes (11.7.4.2; below). A transparency group, a tiling pattern's cells and the implicit group of
    a combined fill and stroke paint every plate when composited (Table 146, last row). Combined fill and
    stroke (B, B*, b, b*, text modes 2 and 6) whose fill and stroke both keep plates, with equal alphas,
    and with an alpha below 1, a blend mode or a soft mask, is a non-isolated, non-knockout group in which
    both are painted at alpha 1 with the compatible mode, composited with the object's alpha, mode and
    soft mask (11.7.4.4, first case); in the other cases fill and stroke are painted one after the other,
    as on the RGB path (the second case's knockout group is not made there either). Soft masks are
    computed on the RGB path, so their groups never see plates (11.7.3: "spot colours shall not be
    available in a transparency group XObject that is used to define a soft mask"). A group's /CS does not
    change the plates (it already only approximates on the RGB path): process names in a Separation inside
    an RGB group mark the process plates instead of turning to the alternate (11.7.3) — approximated.
  - Non-separable blend modes (11.3.5.3, 11.7.4.2; the modes of D32): on plates, the CMYK rule of 11.3.5.3
    applies: C, M and Y blend together as the complementary R, G and B (the additive plate values of the
    first pass, with D32's Lum, SetLum, Sat, SetSat and ClipColor); K is the backdrop's for Hue,
    Saturation and Color and the source's for Luminosity; spot plates take Normal, the modes being neither
    separable nor white-preserving (11.7.4.2). Kept plates enter the blend as the kept source of the
    implicit group of 11.7.4.3, as under the separable modes (`Render_Engine.Execute.Into_Plates`).
    Ghostscript 10.02.1 (`-dUseFastColor=true`, so naive CMYK) gives the same plates: Luminosity of
    magenta 0.5 (OPM 1) over cyan 0.5: pdflib 52 180 180, Ghostscript 53 180 180; Hue of M 0.5 K 0.8 over
    C 0.3 K 0.4: the same tints C 0.070, M 0.117, Y 0, K 0.4 (Ghostscript shows them as 1 - min (1, c + k),
    135 123 153; pdflib's naive (1 - c) (1 - k) gives 142 135 153). MuPDF 1.23.10 does not simulate
    overprint on pages with a blend mode.
  - Transfer functions (D32) on plate pages: applied as on the RGB path, to the RGB result after the
    plates are shown and after the output-profile conversion, per pixel from the topmost fully opaque
    object (11.7.5.2). The first plate pass records the per-pixel transfer set (shape and opacity are the
    same in every pass); the later passes do not. Ghostscript 10.02.1 with `-dOverprint=/simulate` does
    not apply TR at all (it does without simulation); pdflib follows the clause, so an overprinting object
    under an inverting transfer function shows the inverted overprint colour.
  - Showing the plates (10.8.3, separation simulation): the process plates are converted together to
    sRGB, through the list's CMYK output intent profile (D30) when it has one, else naively as on the RGB
    path; each spot plate with ink is its appearance at that tint; these are multiplied in linear light
    (IEC 61966-2-1) with a white matte. 10.8.3 converts every separation alone to flat XYZ; converting
    CMYK jointly keeps the output intent's colour exactly where nothing overprints, and multiplying
    linear sRGB rather than XYZ components differs only by the sRGB primaries. Pixels without spot ink
    are the process colour unmodified. An Opaque_Colour background is the paper: plates start white and
    the result is multiplied by it (on the RGB path it is the backdrop). Every plate render flags
    `Approximate_Colour`. With an output intent, DeviceRGB and DeviceGray objects on plate pages pass
    through naive CMYK and the profile, as on a press (Ghostscript draws them so too), which changes
    their colour compared with the RGB path.
  - Approximated (flagged `Approximate_Colour`, never silent): images in the other spaces (DeviceGray,
    DeviceRGB, calibrated, Lab, ICCBased gray and RGB, a JPX image's own space) paint the complements of
    their RGB samples as process colour (a gray image on C, M and Y rather than K), as do images of a
    Separation or DeviceN space with a colorant beyond the spot plates and those of a first list kept
    after the second compilation failed (a stencil mask paints the current colour's ink exactly);
    shadings in the other spaces paint their colour as process colour, as do Separation and DeviceN
    shadings with a colorant beyond the spot plates; a 33rd spot colorant; the group /CS rule above.
  - Reference comparison (10 x 10 pt test pages of D33-01..05 at 72 dpi; pdflib naive, Ghostscript
    10.02.1 `-sDEVICE=ppmraw -dOverprint=/simulate` (its default CMYK ICC profile except on pages with a
    blend mode, where `-dUseFastColor=true` takes effect), MuPDF 1.23.10 `mutool draw -c rgb` (built
    without ICC: naive r = 1 - min (1, c + k); it simulates by default, `-O 1`)): cyan 0.4 under magenta
    0.5 with OPM 1: pdflib 153 128 255, MuPDF 153 128 255, Ghostscript 157 134 190 (its profile; both
    plates kept); OPM 0: 255 128 255 = MuPDF, Ghostscript magenta only; all-zero CMYK in OPM 1 leaves the
    backdrop in all three; Separation Cyan over magenta 153 128 255 in all three readings; gold (CMYK 0
    0.3 1 0 at tint 1) 0.6 over cyan 0.4: 153 209 102, MuPDF 153 210 102 (it adds the spot's CMYK
    equivalent to the process plates), Ghostscript keeps both; DeviceRGB 0.6 0.8 1 over gold: pdflib 153
    167 102, MuPDF 154 160 102, Ghostscript keeps the gold too (Table 146); an RGB image over gold:
    pdflib 153 209 102, MuPDF 153 210 102, Ghostscript keeps the gold; DeviceN [Magenta Gold] 0.4 0.7
    over CMYK 0.5 0 0 0.2: plates agree with MuPDF (its 77 49 26 follows from them by its formula), pdflib
    102 95 59; /All 0.3 over gold: plates agree with MuPDF; a stencil mask, text (a Type 3 glyph) and a
    DeviceCMYK shading overprint like a fill in all three, and a shading ignores OPM in all three;
    Multiply with OPM 1, cyan 0.5 under magenta 0.5: pdflib 64 128 255 = Ghostscript (fast colour) 64 128
    255, the implicit group of 11.7.4.3 darkening the kept cyan to 0.75, while MuPDF 1.23.10 does not
    simulate overprint on a page that uses a blend mode (127 127 255); Screen: pdflib 191 255 255,
    Ghostscript 192 255 255; ca 0.5: pdflib 128 191 255, Ghostscript (fast colour) 128 191 255, MuPDF
    128 192 255;
    fill and stroke with ca = CA = 0.5 where they overlap: pdflib 128 191 255, MuPDF 128 192 255,
    Ghostscript the same as a single fill (one object, 11.7.4.4); a non-isolated group overprinting
    magenta keeps the backdrop cyan in pdflib and Ghostscript (MuPDF loses the overprint inside groups:
    255 127 255); an isolated group knocks the cyan out in all three. Other values differ only by the
    CMYK conversion (MuPDF's c + k rule, Ghostscript's profile).
  - Reference comparison of images (the 10 x 10 pt pages of D33-09 at 72 dpi): Ghostscript 10.02.1
    `-sDEVICE=tiffsep` (its separations, read directly) has pdflib's plate tints within 1/255 in all 12
    cells: a CMYK image C 0 M 0.502 Y 0 K 0.502 under magenta 0.2 in nonzero mode keeps its K (K 0.502, M
    0.2; pdflib naive 127 102 127, Ghostscript `-dOverprint=/simulate` 146 125 137 through its profile,
    before this change pdflib 127 204 127); the same image over gold 0.6 keeps the gold plate; a CMYK image
    with op in nonzero mode erases the cyan backdrop (C 0, M 0.502); the same samples inverted by Decode,
    through Indexed DeviceCMYK and as an inverted CMYK JPEG give K 0.502, M 0.2 alike; a Separation Gold
    image 0.6 over cyan 0.4 keeps the cyan (C 0.4, Gold 0.6; pdflib 153 209 102), without overprint erases
    it; DeviceN [Magenta Gold] 0.4 0.702 over C 0.5 K 0.2 gives C 0.498, M 0.4, K 0.2, Gold 0.702; /All
    0.302 marks C, M, Y and K with 0.302 (pdflib 124 124 124); a CMYK image with a half SMask over cyan,
    then the magenta: C 0.2, M 0.2, K 0.251. MuPDF 1.23.10 keeps no image plates (the later magenta
    erases the image: 255 204 255) and does not draw the Separation and DeviceN images at all (it exits
    with status 1 after rendering).
  - Reference comparison of shadings (the pages of D33-10, 72 dpi, Ghostscript `tiffsep` as above): gold
    0.6 by `sh` over cyan 0.4 with OPM 1 keeps the cyan (C 0.4, Gold 0.6; pdflib 153 209 102, before this
    change 255 209 102) for axial, radial and type 4 mesh shadings, a shading pattern fill and stroke,
    and erases it without overprint, in Ghostscript and pdflib alike; a DeviceN [Magenta Gold] pattern
    0.4 0.7 over C 0.5 K 0.2 gives C 0.498 M 0.4 K 0.2 Gold 0.702 in both; the /Background 0.3 of an
    unextended axial pattern keeps the cyan with Gold 0.298 (pdflib 153 233 178). Ghostscript does not
    paint the type 1 shading of D33-10 (a sampled function of two inputs over [0 10] x [0 10]), without
    overprint either; pdflib and MuPDF do. MuPDF 1.23.10 paints every spot shading as its alternate
    process colour, erasing the cyan (255 210 102), as pdflib did before.
  - Reference comparison of many spots (the page of D33-11: 33 Separation spaces, each spot shown as
    yellow): spot 0.6 over cyan 0.4 with OPM 1 keeps the cyan in pdflib (153 255 102) for the 1st, 20th
    and 32nd spot; Ghostscript 10.02.1 (`-dOverprint=/simulate`, and `tiffsep -dMaxSpots=40`, whose
    separations show C 0.4 and the spot 0.6) agrees up to the 28th spot (32 colorants) and paints
    nothing at all for the 29th and later ones (the cyan alone); pdflib's 33rd spot erases the cyan and
    shows its alternate (255 255 102). MuPDF 1.23.10 does not render these pages with its simulation
    on ("Ignoring error during interpretation", a blank page); with `-O 0` it draws the knockout.
  - Tests D33-01 to D33-08 (`Pdflib.Testing.Test_Overprint`, exact pixels unless noted): DeviceCMYK in
    OPM 0 and 1 over a CMYK backdrop, all-zero CMYK, K, DeviceGray, DeviceRGB, Indexed CMYK, the option
    off (knockout, no Unsupported report), the flag (01); Separation of a process name, spot over
    process and process over spot (on and off), DeviceRGB over a spot, DeviceN, /All and /None (02); OP
    for strokes, op for fills, op defaulting to OP (03); an image, a stencil mask in nonzero mode,
    shadings and Type 3 text (04); non-isolated and isolated groups, Multiply, Screen, constant alpha,
    combined fill and stroke (05); identical bytes with the option on and off for a page with spots,
    CMYK and transparency but no overprint and for overprint without effect, and a CMYK output intent where paint that does not overprint looks the
    same within one level (06); Luminosity and Hue on plates, K from the source and from the backdrop
    (07); an inverting transfer function on a plate page, with the option on and off (08); CMYK images
    keeping their K under a later overprint, the option off, nonzero mode not applying to images, a CMYK
    image over a spot, Decode, Indexed CMYK, Separation images with and without overprint, a DeviceN
    image, /All, an SMask, /Interpolate, an inverted CMYK JPEG, two pages sharing an image through the
    cache, and a page of CMYK and spot images without overprint byte-identical with the option off (09);
    axial, radial, function-based and mesh shadings in a spot colour by `sh`, with and without overprint,
    shading patterns filled and stroked, a DeviceN pattern, a pattern's /Background, a DeviceCMYK shading
    under an output intent shown as a CMYK fill, and spot shadings without overprint byte-identical (10);
    33 spot colorants on a page: the first, the 20th and the 32nd keep the cyan under them, process
    magenta keeps the 32nd, the 33rd and an image in it are their alternate's process colour with
    `Approximate_Colour` (11).
- D35 (after phase 16, 2026-12-25, at the user's decision: search options, off by default): search compares
  compatibility-equivalent text and folds case for Turkic languages on request. ISO 32000-2 leaves the text of
  a glyph to its ToUnicode map (9.10.2, 9.10.3) or ActualText (14.9.4): the 9.10.3 example maps ligature
  glyphs to their letters, but files equally map them to U+FB01 and the like, write full-width or
  superscript forms, or compatibility jamo, so a canonical comparison misses them. pdflib's extracted text is
  unchanged; only the comparison changes.
  - `Search_Options.Normalize_NFKC` (default False): UAX #15 compatibility equivalence for Unicode 17.0.0.
    Compatibility decompositions are the `<tag>` forms of UnicodeData.txt field 5, applied recursively with
    the canonical ones (Hangul algorithmically, as before), then canonical ordering and canonical composition
    with the existing Full_Composition_Exclusion set; the comparison is on NFKC. Normalize_NFKC includes
    everything Normalize_NFC does (NFKC is canonical composition of NFKD), so Normalize_NFC is then
    irrelevant. With `Case_Fold` it is compatibility caseless matching as Unicode §3.13 D146 defines it:
    NFKD (toCasefold (NFKD (toCasefold (NFD (X))))), then canonical composition, which keeps equality since
    composition is injective on canonically decomposed text. The second folding matters: U+3371 SQUARE HPA
    decomposes to h P a. (This is D146, not ICU's NFKC_Casefold, which also removes default ignorables.)
    With Normalize_NFC and Case_Fold the comparison stays D145, NFD (toCasefold (NFD (X))), as before.
  - `Search_Options.Turkic_Folding` (default False): with `Case_Fold`, the CaseFolding.txt status T entries
    replace the C and F entries of the same code points (U+0049 → U+0131, U+0130 → U+0069), as the file's
    header specifies for Turkish and Azerbaijani; without `Case_Fold` it has no effect. The header warns
    that T alone does not keep canonical equivalence (U+0130 is I + U+0307 canonically), so pdflib adds the
    rule of the Turkic lowercase mapping in SpecialCasing.txt (Unicode §3.13 Table 3-17, Before_Dot): an
    I followed by U+0307 with no intervening character of combining class 0 or 230 folds to i and the
    dot is dropped, the i covering both characters. So İ, I + U+0307 and their NFD all fold to i, I to ı.
  - Source ranges: every step maps one scalar to scalars carrying its source range (an expansion such as
    ﬁ → f i or ㎏ → k g gives each part the ligature's range, so a match of "i" alone reports the whole
    ligature), and every contraction (composition, as ㄱ ㅏ → 가 from two compatibility jamo, the Turkic
    I + U+0307, white-space runs) gives the result the union of its parts' ranges. Whole_Word, KMP
    matching, ordering and bounds are unchanged and see the normalized scalars.
  - Data: tools/import_assets (`import_assets-unicode_tables.adb`) now also emits, from the pinned
    UnicodeData.txt and CaseFolding.txt (no new files; checksums in share/ASSETS.md), the compatibility
    decompositions, one level: those to one code point as 1,249 runs of consecutive code points mapping to
    consecutive targets (2,685 code points in 3 × 1,249 numbers), the 1,148 longer ones as code, offset and
    target arrays (2,928 targets); and the two T entries. The data unit gained a third part package; every
    generated file stays under 1,000 lines.
  - Resources: a character expands to at most 18 scalars under every transformation (U+FDFA; the tests
    check every code point). Search reserves three units of work per character before normalizing a page,
    as before, and now reserves the rest of what normalization produced when it is longer, failing with
    Resource_Limit_Exceeded under `Operation_Work_Bytes` (`limit_exceeded`) otherwise.
  - Verified: the whole NormalizationTest-17.0.0 (tests/fixtures/unicode, checksum identical to
    https://www.unicode.org/Public/17.0.0/ucd/NormalizationTest.txt, downloaded and compared on
    2026-12-25): for every line c4 = NFKC (c1..c5) and c5 = NFKD (c1..c5), and the NFD columns; every
    code point outside part 1 is its own NFKC and NFKD; every code point's D146 form, D145 form and
    Turkic D146 form is closed (normalizing it again changes nothing). Against references, for every code
    point assigned in Unicode 15.0 (286,719; their decompositions are stable, Unicode's normalization
    stability policy): pdflib's NFKC and NFKD of each equal ICU 74.2 (`uconv -x Any-NFKC`, `Any-NFKD`;
    286,709 compared, the line terminators left out) and Python 3.12 unicodedata 15.0.0 with no
    difference, and pdflib's NFKC with Case_Fold equals D146 computed with Python's `str.casefold` and
    `unicodedata.normalize` (NFC of NFKD (casefold (NFKD (casefold (NFD (X)))))) with no difference.
    Tests D35-01 (conformance, every code point, closure), D35-02 (expansions, contractions and origins,
    full-width, superscripts, U+3371, Turkic folding and the Before_Dot rule), D35-03 (search through ﬁ,
    full-width letters, ², ㎏ and compatibility jamo with ranges and quads; Whole_Word), D35-04 (İSTANBUL
    finds istanbul only with Turkic_Folding, with NFC and NFKC too; I and ı; no effect without
    Case_Fold), D35-05 (a page of 2,000 U+FDFA fails under a work limit that the literal search fits).
- D36 (after phase 16, 2026-12-25, extends the plan's §14 search at the user's decisions: UAX #29 for all
  scripts, ICU's Thai, Lao, Khmer and Burmese dictionaries, per-character boundaries for Chinese and
  Japanese, no new option): `Search_Options.Whole_Word` accepts a match only when it starts and ends on a
  word boundary of the page's original text and covers its original characters wholly. Before, a match
  edge that was a word character (General_Category L, M, N, Pc) had to be next to a non-word character.
  - Boundaries (`Pdflib.Internal.Word_Breaks`): the default word boundary rules WB1 .. WB999 of UAX #29
    revision 47 (Unicode 17.0.0), with WB3c (ZWJ before Extended_Pictographic), WB3d, WB4 (Extend,
    Format and ZWJ belong to the element before them except after sot, CR, LF and Newline; the rules
    after WB4 see the elements, with one element of lookahead and two of lookbehind) and WB15/WB16
    (regional indicator pairs), in one pass with a fixed state. Data: `WordBreakProperty.txt`,
    `emoji-data.txt` (Extended_Pictographic), `Scripts.txt`, `LineBreak.txt` and General_Category from
    `UnicodeData.txt`, all Unicode 17.0.0, pinned in `share/data/unicode` and compiled into
    `pdflib-internal-word_break_data.ads` (1,294 ranges of equal class).
  - Dictionary scripts, as ICU 79.1 (tag `release-79.1`, `icu4c/source/common/dictbe.cpp`,
    `dictionarydata.cpp`, `rbbi_cache.cpp`, `data/brkitr/rules/word.txt`): ICU's sets
    [[:Thai:]&[:LineBreak=SA:]], [[:Laoo:]&[:LineBreak=SA:]], [[:Khmr:]&[:LineBreak=SA:]] and
    [[:Mymr:]&[:LineBreak=SA:]] (Script, not Script_Extensions). First ICU's word rule tailoring applies
    to them: such a character other than Extend/Format/ZWJ counts as ALetter (ICU's `$ALetterPlus`), so
    a run, with letters, digits and marks joined to it, is one segment. Then each maximal run of one
    set's characters inside one segment (ICU's dictionary range: leading marks attached to a space or
    standing at the start are not in it) loses its inner boundaries and gets the breaks of
    `divideUpDictionaryRange` of ICU's ThaiBreakEngine, LaoBreakEngine, KhmerBreakEngine or
    BurmeseBreakEngine, ported statement by statement: PossibleWord with up to 20 candidates and the
    longest-prefix count of `BytesDictionaryMatcher::matches` (including its count of the failing
    character, its stop at a final value and at the range end); three words of lookahead (the first
    candidate followed by two dictionary words, else the last followed by one, else the longest); a
    non-word is combined with a preceding word of fewer than 3 characters whose position shares fewer
    than 3 characters with a dictionary word, scanning to the next end-of-word/begin-of-word pair
    followed by a dictionary word (ICU's fEndWordSet and fBeginWordSet per script); never a break before
    a combining mark (the set's General_Category M and U+0020); Thai's PAIYANNOI and MAIYAMOK suffix rule;
    no breaks in a run of 4 characters or fewer (Thai) or 3 or fewer (the others); no break at the run's
    end. ICU's byte transform is kept: U+200D is 16#FF#, U+200C 16#FE#, a character outside base .. base
    + 16#FD# becomes U_SENTINEL, which BytesTrie reads as 16#FF#.
  - Dictionaries: `thaidict.txt` (26,383 words), `laodict.txt` (30,550), `khmerdict.txt` (81,028) and
    `burmesedict.txt` (41,120) of ICU `release-79.1`, pinned with ICU's `LICENSE` (Unicode License v3 and
    the lists' own notices) in `share/data/icu` (URLs and SHA-256 in `share/ASSETS.md`), read as ICU's
    gendict reads them and compiled by `import_assets` (`Word_Breaks`, `Dictionaries`) into one minimal
    acyclic automaton per list: 293,376 arcs of 32 bits, five base-92 characters each, in 17 constant
    string parts of at most 18,000 arcs (`pdflib-internal-dictionary_parts-part_*.ads`, 1.47 MB of
    read-only data, not copied at elaboration). A lookup follows at most one arc list per character.
  - Chinese and Japanese: no tailoring. The UAX #29 rules put a boundary around every Han ideograph and
    Hiragana character (WB999) and keep Katakana runs together (WB13, WB13a/b); Hangul syllables are
    ALetter (Korean is written with spaces).
  - Search: the boundaries are computed on the page's extracted text (before case folding, NFC and white
    space normalization). A match of normalized units S .. K covers the source characters F .. L (the
    union of its units' origins); it is whole when there is a boundary before F and after L and neither
    unit S - 1 nor unit K + 1 comes from a character in F .. L (half of a folded ß, or one character of
    a decomposition, is not whole). A normalized white-space unit covers its whole run, so a query edge
    at a space falls on the boundary before or after the run.
  - Behaviour changes for space-separated text, all as UAX #29 specifies: "can't" and "l'objectif",
    "3.14" and "3,456", "e.g", "foo.bar" and "a_b" are single words, so "can", "3" or "foo" no longer
    match inside them; hyphens, slashes, other punctuation and white space still separate words; a query
    that begins or ends with a space needs a boundary there (WB3d keeps a run of spaces together); emoji
    sequences (ZWJ, flags) are not split. Han and kana now give whole-word matches at every character.
  - Deviations from ICU (each where UAX #29 decides instead): SA characters of scripts without a
    dictionary (Tai Tham, Tai Viet, Tai Le, New Tai Lue, Ahom and others) keep the default rules, a
    boundary around each base character, where ICU makes the whole run one word; ICU's other tailorings
    of its word rules (Hangul syllable runs, Kana-Kanji runs passed to its CJK dictionary, rule status
    values) are not applied; the Unicode data is 17.0.0 also for the sets. Bounded: the rules keep a fixed
    state; a run is divided with three fixed lists of 20 candidates and lookups of at most the longest
    word (33 characters), so time and memory are linear in the page text, charged with the normalization
    (16 characters per step) and the boundary array (one byte per character) reserved as work.
  - Reference comparison (ICU 74.2 through PyICU 2.12, `BreakIterator.createWordInstance` for th, lo, km,
    my; same word lists and engines as 79.1, see `tests/fixtures/MANIFEST.md`): equal boundaries on all
    20,107 texts of a scratch run (5,000 random texts per language and the ICU test texts), all 12,107 of
    a run with Latin letters, digits, punctuation, line ends and U+200B mixed in, and all 347 lines kept as
    `tests/fixtures/unicode/IcuWordBreaks.txt`. Without the tailoring and the dictionary ranges inside
    segments, 60 of 1,307 texts differed (leading marks, Thai digits between Thai words, ZWJ between
    Khmer runs). 176,659 Thai characters of dictionary words take 0.06 s.
  - Tests (`Pdflib.Testing.Test_Word_Breaks`): all 1,944 lines of Unicode 17.0.0's WordBreakTest.txt with
    and without dictionaries (D36-01); the 347 ICU reference lines, a Thai sentence, MAIYAMOK, a short
    run, Khmer, Lao and Myanmar sentences, and Thai without dictionaries (D36-02); whole-word search for a
    Thai dictionary word inside a run, two words, the last word, no match across a word boundary or for
    a word's prefix, one ideograph, ideographs with kana, a Katakana run whole and not in part, "can't",
    "3.14", "foo.bar", "e.g", a hyphen, white space at match ends, and half of a folded ß (D36-03).
- D34 (after phase 16, 2026-12-25, at the user's decisions: visibility expressions, and usage application
  applied with the render options): optional content is decided completely. Until now a visibility
  expression and the Zoom, User and Language categories were Unsupported_Feature (Strict) or omitted
  content (Best_Effort), and usage application was decided once, at build, for the build intent's event.
  - Visibility expressions (ISO 32000-2 8.11.2.2, Table 97): an OCMD's /VE, when present and not null, is
    used in preference to /OCGs and /P. An expression is an array whose first element is And, Or or Not
    followed by groups and expressions, direct or by reference; Not has exactly one operand, And and Or at
    least one; a group's ON is true. A null operand and a reference to a missing object are ignored, as
    the clause prescribes for /OCGs ("Null values or references to deleted objects shall be ignored"); an
    And or Or left without operands, or Not of nothing, has no value, and an expression without value has
    no effect (the content is visible), as an OCMD without groups (Table 97). A group outside the
    configuration's /Intent or not listed in /OCProperties /OCGs has no effect and counts as ON, as it
    already did for /P. Malformed expressions (another first element, a wrong number of operands, an
    operand that is neither group, array nor null, /VE not an array) are `Optional_Content_Unsupported`
    with Invalid_Document in both modes, as malformed memberships already were (an annotation with one
    is dropped in Best_Effort, as for any failing annotation). An array reached again through a reference
    on its own path is `Object_Cycle` (Invalid_Document); expressions nest at most
    `Optional_Content.Max_Expression_Depth` = 32 levels (deeper: `Limit_Exceeded`,
    Resource_Limit_Exceeded); every operand is charged to the operation's work.
  - Usage application (8.11.4.3 /AS, 8.11.4.4 Tables 100 and 101, 8.11.4.5): the usage application
    dictionaries of the default configuration /D /AS apply, for the events View, Print and Export; those
    of the alternate configurations in /Configs never do (pdflib applies no configuration but /D), and an
    /AS entry with another /Event is ignored. Each application names the categories (/Category) to
    consult for the groups it lists (/OCGs); only listed groups are affected. Each category of a group's
    /Usage gives a recommendation: View its ViewState, Print its PrintState (absent: the state is "left
    unchanged", no recommendation; Subtype does not matter), Export its ExportState; Zoom ON when the
    magnification is at least min (default 0) and below max (default infinity), else OFF; User ON when one
    of the caller's identifications has the entry's Type (Ind, Ttl, Org) and exactly equals one of its
    Name strings (a text string or an array of them, compared in UTF-8), else OFF; Language ON for a group
    whose Lang equals the caller's language (ASCII case-insensitive), and, when no group of the same
    application matches exactly, for a group with Preferred ON whose primary subtag matches ("the
    language matches but not the locale"), else OFF. A category the group's /Usage has no entry for (as
    object 4 of the clause's example under Zoom), a category name outside Table 100 (CreatorInfo,
    PageElement, any other) and a malformed User or Language entry (a warning, `Object_Malformed`) give
    no recommendation. A group's state is ON when every recommendation of every application of the event
    that lists it is ON, OFF when one is OFF (8.11.4.4: "If all the entries yield a recommended state of
    ON, the group's state shall be set to ON; otherwise, its state shall be set to OFF"; "ON only if all
    categories in all the usage application dictionaries it appears in have a state of ON"), and its
    initial /D state (BaseState, ON, OFF) when it receives none. Print and Export are applied over the
    initial states, not over those of the View event: a library render is a printing or exporting
    application, not an interactive viewer whose View adjustments are current (8.11.4.5).
  - Settings (`Pdflib.Optional_Content.Usage_Settings`, the `Optional_Content` field of
    `Rendering.Render_Options` and `Text.Extraction_Options`): `Event` (From_Intent, the default: View or
    Print as the list's build intent; View, Print, Export); `Zoom` (0.0, the default: when rendering, the
    device matrix's pixels per canonical unit, the square root of the absolute value of its determinant,
    DPI / 72 for `Render`, so 72 dpi is 1.0 = 100 %; in extraction and `Display_Lists.Is_Shown` 1.0; a
    negative or non-finite zoom is Invalid_Argument); `Users` (up to 8 identifications of a kind and a
    UTF-8 name of at most 128 bytes; none, the default: the User category gives no recommendation, since
    the clause matches "the user's identification" and there is none); `Language` (a BCP 47 tag of at most
    128 bytes; empty, the default: the Language category gives no recommendation, the clause's rule
    presupposing an application language); `Apply_Usage` (True; False keeps every group at its initial
    /D state, the state 8.11.4.5 calls "the initial state used by all PDF processors" and that NOTE 2
    offers as a preview without automatic adjustment). With the defaults nothing is unsupported: the
    View event (or Print for a list built for printing) applies with the zoom of the render.
  - Display lists: groups listed in any /D /AS application are managed. The compiler folds every /OC
    decision it can: content whose visibility no setting can change is shown or hidden at build as before
    (hidden content still updates the graphics state and is not compiled into paint). Content that a
    managed group decides is compiled and its painting commands (fills, strokes, images, shadings, text
    runs and their glyphs) and glyph clusters carry a condition (`Display_Commands.Command.Visibility`,
    from 1; 0 always shown): a node of the list's `Optional_Content_States` table (a group, And, Or, Not),
    nested content the conjunction of its enclosing conditions, a pattern cell or mask group none of its
    own (the command using it carries it). The table holds the managed groups' initial states and
    usage entries and the applications, and is reserved in the list's pool (192 bytes per group, 32 per
    node, 8 per index, names by length). A render evaluates the conditions once for its settings and
    device matrix (working memory reserved) and skips painting commands whose condition does not hold;
    extraction skips glyphs and ActualText spans likewise; `Display_Lists.Is_Shown` gives a visitor the
    same answer. Search builds and extracts with the defaults. The build intent still selects annotations
    by their flags (NoView, Print).
  - Diagnostics: `Optional_Content_Unsupported` remains for malformed optional content (Invalid_Document)
    and the information note for /OC without /OCProperties; it is no longer produced with
    Unsupported_Feature.
  - Tests D34-01 to D34-10 (`Pdflib.Testing.Test_Optional_Content`, rendered pixels): expressions And, Or,
    Not, nested, VE over OCGs and P, null and missing operands, an expression without groups, indirect
    arrays, a null /VE (01); seven malformed expressions in both modes, a self-referencing and a
    two-array cycle, 31, 32 and 33 levels (02); View, Print and Export for each event, a category applied
    for another event, PrintState absent, an initially OFF group set ON, the build intent's event and a
    list built for printing rendered for viewing (03); zoom at 72, 108 (the min boundary), 144 and 216 dpi,
    explicit, under a tile's matrix, for the Print event and a negative zoom (04); user kinds, an array of
    names, a UTF-16 name, exact comparison, two identifications, an invalid Type (05); language exact,
    case-insensitive, preferred partial, the language alone, per application, no match (06);
    `Apply_Usage` False (07); /Configs not applied (08); categories and applications combining, unknown
    categories and events (09); extraction for View and Print, a form, an image, nested conditions and an
    annotation following the zoom and event, a visitor with `Is_Shown`, an invalid extraction zoom (10).
    P06-02, P12-02 and P12-04 now expect the expressions and the zoom usage to be decided.
  - Compared (not committed tests) with MuPDF 1.23.10 (`mutool draw`), Poppler 24.02 (`pdftoppm`) and
    Ghostscript 10.02.1 (`ppmraw`, also `-dPrinted` and `-dPrinted=false`) at 72 and 144 dpi, red squares
    shown (r) or not (w). A page of ten expressions with A ON, B OFF, C ON ([And A C], [And A B], [Or B A],
    [Not B], [Not A], [Or [And A B] [Not [Or B [And B C]]]], VE [Not A] over /OCGs [A] /P /AllOn,
    [And A null], [And B missing], [Or B missing]): pdflib rwrrwrwrww; Poppler rwrrwrwrwr, which differs
    only in the last, counting a reference to a missing object as true where pdflib ignores it as the
    clause says for /OCGs; MuPDF and Ghostscript show all ten (rrrrrrrrrr: neither evaluates /VE, and an
    OCMD without /OCGs has no effect). A page of nine groups in a View application of [Zoom View User
    Language] (max 1.5, min 1.5, ViewState OFF, PrintState OFF, ExportState OFF, a user, en-US, en-GB
    preferred, de) plus Print and Export applications: pdflib rwwrrrrrr at 72 dpi and wrwrrrrrr at 144
    dpi; MuPDF rrwrrrrrr at both (it applies ViewState, not Zoom; with no user or language set it shows
    those groups as pdflib does); Poppler and Ghostscript rrrrrrrrr at both (no usage application; also
    with `-dPrinted`, which leaves the PrintState OFF group shown). None of the three applies Print or
    Export usage from a command line, so those follow the clause alone.
- D37 (after phase 16, 2026-12-25, at the user's request to close the remaining colour and painting gaps, and
  the decisions: CMYK page groups, 32 spot plates kept): six features that were Unsupported_Feature (Strict)
  or omitted (Best_Effort) are implemented.
  - Type 0 functions with Order 3 (ISO 32000-2 7.10.2): cubic spline interpolation, read as the Catmull-Rom
    spline through the samples (its weights for a fraction t: (-t³ + 2t² - t) / 2, (3t³ - 5t² + 2) / 2,
    (-3t³ + 4t² + t) / 2, (t³ - t²) / 2), neighbours beyond the table clamped to its edge, for functions of
    at most `Functions.Max_Cubic_Inputs` = 4 inputs (4^4 = 256 samples per output) and in each dimension of
    at least 4 samples; other dimensions and functions of more inputs interpolate linearly, as the clause
    allows ("If Order is 3 and the Size of a dimension is less than 4, linear interpolation"). Outputs are
    clipped to /Range as before. Compared: Ghostscript 10.02.1 within 3 levels on the D37-01 wave;
    MuPDF 1.23.10 ignores Order (linear).
  - Unknown blend modes (8.4.5 Table 57, 11.3.5): an unrecognised name is Normal with a warning
    `Resource_Invalid`; an array without a recognised mode is Normal without a warning (the table: "shall
    use the first blend mode in the array that it recognises, or Normal if it recognises none").
  - A shading pattern's /ExtGState (8.7.4.3, Table 76) is in effect while the pattern paints, by sh-like
    fills, strokes, text and stencil masks: applied over the current graphics state before the paint and
    the state restored afterwards (the clip the paint itself adds is kept). For a fill, the entries that
    do not concern filling (LW LC LJ ML D Font FL SM SA TK, CA, OP) are skipped; for a stroke likewise
    with ca and op. A /ExtGState that is not a dictionary is `Pattern_Invalid`. Compared: Ghostscript,
    MuPDF and Poppler 24.02 ignore the entry; pdflib follows the clause.
  - Stencil masks painted with a pattern (8.9.6.2): the pattern paints where the mask marks, as a path fill
    paints its shape: the coverage of the image's box keeps the samples at or above 0.5 of the mask (with
    /Interpolate as for images), then the pattern fills that coverage, tiling or shading, with the
    pattern's own state. Compared on the D37-04 checkerboard: mean absolute difference per channel from
    Ghostscript 0.19, MuPDF 0.64, Poppler 1.20 with a shading; identical to Ghostscript and MuPDF (0.00),
    Poppler 2.67 with a tiling pattern.
  - Black generation and undercolour removal (10.4.2.4; Table 57 BG, BG2, UCR, UCR2, BG2 and UCR2 first,
    /Default the device default): each function of one input and one output (types 0, 2, 3; Type 4 is
    never run, Best_Effort keeping the default) is sampled at 1,025 points; a pair is stored once per list
    (`Display_Data.Black_Set`, 8 KiB reserved) and painting commands carry it
    (`Display_Commands.Command.Black_Generation`, 0: the default). The conversion is used wherever RGB
    becomes CMYK, which is only on the plates (D33, and the CMYK page groups below): c, m, y the
    complements, k their minimum, cyan = c - UCR (k), likewise magenta and yellow, black = BG (k), each
    clipped to 0 .. 1; for DeviceRGB paints and the RGB of images and shadings without their own plate
    values. pdflib's device default is no black generation and no undercolour removal (black 0), which
    10.4.2.4 leaves to the device and which gives back exactly the RGB colour on display. Compared:
    identical to Ghostscript's tiffsep separations with -dUseFastColor (C 153, M 102, Y 51, K 102 for RGB
    0.2 0.4 0.6 under BG k, UCR k / 2; C 204, M 153, Y 102, K 0 without).
  - The page group's colour space is the page's blending space (11.4.7, 11.6.6): a page whose /Group is
    /S /Transparency with /CS DeviceCMYK (or an ICCBased space of four components) and that uses
    transparency (a constant alpha below 1, a blend mode other than Normal, a soft mask, a knockout group or
    an image with an alpha, `Display_Data.Snapshot.Transparent`) is composited on the CMYK plates of D33
    and shown from them; a page whose painting is opaque gives the same result in RGB and keeps the faster
    RGB path. On such a page without the overprint simulation (`Simulate_Overprint` False) inks knock out
    every plate. A page group that is malformed or whose /CS does not resolve is a warning
    (`Resource_Invalid`) and the page blends in RGB, as before. Nested groups whose /CS differs from the
    page's blending space (DeviceGray, DeviceRGB in a CMYK page, DeviceCMYK in an RGB page) remain
    approximated (`Approximate_Colour`). Compared on CMYK black at alpha 0.5 over red: pdflib composes
    C 0, M 0.5, Y 0.5, K 0.5, shown 128 64 64 with its (1 - c) (1 - k) (D33); MuPDF composes the same
    tints and shows 129 1 1 with 1 - min (1, c + k); Ghostscript, through its ICC profiles, 143 87 69;
    all three give 128 0 0 (145 16 16) for an RGB page group or none.
  - The 33rd and later spot colorant of a page is still drawn through its alternate as process colour
    (`Approximate_Colour`): 32 spot plates is a documented limit (Ghostscript's tiffsep has 56).
  - Tests: D37-01 (`Pdflib.Testing.Test_Transparency`, Cubic_Functions) a five-sample wave, a 3- and
    2-sample table, a four- and five-input DeviceN tint transform; D37-02..06 (Painting_Gaps) unknown and
    array blend modes (02), pattern ExtGState for fills, strokes, after the paint and inside q/Q (03),
    stencil masks with shadings, tiling patterns and a pattern with /ca (04), BG/UCR with identity, half
    and negative functions, BG2 /Default and an RGB page (05), CMYK, RGB, absent and unresolvable page
    groups, opaque and transparent pages and the overprint switch (06). P06-02 now expects the stencil
    mask with a pattern and the shading pattern with an ExtGState to be drawn. Every new check fails on the
    source before D37; the knockout switch's check fails with the switch forced on.
- D38 (after phase 16, 2026-12-25, at the user's request to add the missing annotation appearances): annotations
  without an appearance stream whose look follows from their entries are synthesized (as D21), and form text may
  use Type0 and Type3 /DR fonts. Each was Unsupported_Feature (Strict) or omitted (Best_Effort) before.
  - Redact (ISO 32000-2 12.5.6.23) before it is applied: the outline of each /QuadPoints quadrilateral, else of
    Rect, stroked in /C (red when /C is absent, an empty /C draws nothing) with the border width (1 when 0). The
    standard gives no look; MuPDF draws the same red outline. Malformed /QuadPoints are a warning and draw nothing.
  - Push buttons (12.7.5.2.2): the /MK /I icon (a form or image XObject) and /CA caption arranged by /MK /TP
    (Table 192: 0 caption only, the default; 1 icon only; 2 caption below, 3 above, 4 right of and 5 left of the
    icon; 6 caption over the icon), the caption's share one line high (2, 3) or as wide as its text (4, 5). The
    icon is placed by /MK /IF (Table 250): SW A (default), B (only when bigger), S (only when smaller), N (never);
    S P proportional (default) or A anamorphic; A the leftover's distribution (default 0.5 0.5); FB true fits the
    annotation's Rect without its border (TP 1 and 6 only). An icon is measured by an image's Width and Height or
    a form's BBox under its /Matrix. A malformed IF entry is a warning. Neither MuPDF nor Poppler draws /MK /I
    icons of a button without an appearance.
  - Screen (12.5.6.18): its /MK background, border colour and icon (placed as above inside the border); Movie
    (12.5.6.17): a /Movie /Poster image stream, placed proportionally and centred in Rect. A poster taken from the
    movie file (/Poster true) and a Movie without a poster stream stay `Unavailable_Static_Appearance`, as do the
    subtypes with no static content outside an appearance stream: PrinterMark, TrapNet, Watermark, 3D,
    Projection, RichMedia and unknown subtypes.
  - Text-field values (/V, /RV) held in text streams (7.9.3), decoded through the stream's filters, PDFDocEncoding
    or UTF-16 with its byte order mark.
  - Form text in /DR fonts of type Type3 (glyph widths through the font matrix, as for text in content) and Type0
    with a horizontal CMap: every two-byte code of the font is mapped through its ToUnicode or CID-to-Unicode
    mapping, and a character is shown with its lowest code, one whose glyph the font has (not .notdef) preferred,
    since subset fonts lack many CIDs of their collection. A vertical Type0 font, and one-byte or longer codes of a
    Type0 font's CMap, are not used: such a font is a `Font_Invalid` warning and the text uses the standard 14
    font its name suggests, as for other unusable /DR fonts. Building the code table walks 65,536 codes once per
    synthesized annotation (a few milliseconds).
  - Tests: D38-01..04 (`Pdflib.Testing.Test_Annotation_Text`, Missing_Kinds) Redact with and without /C and
    quadrilaterals, transparent and malformed (01); push-button icons under TP 0, 1, 2, 5 and 6 and IF SW A, B, N,
    S A, FB and a malformed A, Screen backgrounds and icons, Movie posters, a poster from the file and a Movie
    without one (02); stream values in PDFDocEncoding and UTF-16 (03); a Type0 font whose first code for a
    character has no glyph, a vertical Type0 font and a Type3 font with a 0.002 font matrix right aligned (04).
    The earlier checks that expected these to be missing now use a 3D annotation, or expect the drawing. Run
    against the source before D38, each part (Redact, push buttons, Screen and Movie, stream values, Type0, Type3)
    fails at its first check; breaking the glyph preference or scaling Type3 widths twice fails D38-04.
- D39 (after phase 16, 2026-12-25, at the user's request to add nested group colour spaces): every isolated
  transparency group with /CS composites in its own blending space (ISO 32000-2 11.3.4, 11.6.6), which was
  approximated (`Approximate_Colour`) when it differed from the page's, and Unsupported_Feature for calibrated
  spaces.
  - The compiler records the space on the group's Begin_Group command (`Display_Commands.Command.Group_Space`,
    `Blending_Space`): DeviceGray, DeviceRGB and DeviceCMYK exactly; CalGray, CalRGB and ICC-based spaces in the
    device space of as many components (`Approximate_Colour`); Lab, which 11.3.4 excludes, as a warning
    (`Resource_Invalid`) with the parent's space. A non-isolated group's /CS is ignored, as 11.6.6 says; such a
    group always inherits. A DeviceGray (or one-component) page group makes the whole page blend in gray.
  - Gray: every colour painted into a gray group is converted to gray (0.3 R + 0.59 G + 0.11 B, 10.4.2.2) and
    composited as three equal components; the group is painted into its parent as that gray.
  - An RGB or gray group inside CMYK (a CMYK page group, the overprint plates, or a CMYK group): on each plate pass
    its content runs once more in RGB from a transparent backdrop (it is isolated); its spot colorants are left to
    their own plates (a paint's process part only, a spot paint white there). When the group ends, the process
    plates of the pass are replaced by that RGB result converted to CMYK, with the BG and UCR in effect at Do
    (D37; the device default is no black generation), gray as black alone (10.4.2.3); its spot plates and alpha
    stay as composited. An image or shading marking plates inside such a group is drawn from its RGB samples
    (`Approximate_Colour`).
  - A CMYK group inside RGB or gray: its content is composited on process and spot plates of its own (every pass
    of D33), shown in sRGB through the CMYK output intent or naively as plate pages are (`Approximate_Colour`),
    and that result is painted into the parent as one object with the alpha, blend mode and soft mask in effect at
    Do. A page with such a group is compiled again with image tint planes, as overprinting pages are.
  - Nesting alternates these two mechanisms; each level runs its group's content once more per pass, bounded by
    Transparency_Group_Depth and the work budget. Soft-mask groups are still computed in RGB.
  - Compared with MuPDF 1.23.10 on 10 x 10 pages (red, then black at alpha 0.5): a gray group 77 (MuPDF 76); a
    CMYK group on an RGB page C 0, M 0.5, Y 0.5, K 0.5 in both, shown 128 64 64 (MuPDF 129 1 1 with
    1 - min (1, c + k), the difference recorded under D37); an RGB group on a CMYK page 128 0 0 in both; a gray
    group on a CMYK page 38 in both; a spot colour in an RGB group on a CMYK page 255 204 51 in both. An RGB
    group inside a CMYK group on an RGB page, black at half alpha over it in the CMYK group: pdflib 96 64 64,
    MuPDF 65 1 1, since MuPDF converts the RGB result to CMYK with full black generation (K 0.5) where pdflib's
    device default generates none (D37). Ghostscript converts through its ICC profiles (a gray group 130).
  - Tests: D39-01..05 (`Pdflib.Testing.Test_Transparency`, Group_Spaces) gray groups, a gray page group, a
    non-isolated group's ignored /CS and an RGB group (01); a CMYK group on an RGB page, painted at half alpha,
    and a tile equal to the whole (02); RGB and gray groups on a CMYK page, an isolated group without /CS, and a
    spot colour in an RGB group (03); an RGB group in a CMYK group in an RGB page (04); CalGray, the recorded
    Group_Space and DeviceGray without approximation (05). Run against the source before D39, each part fails
    at its first check. P11-04 and P11-05 now expect a Lab group space to be a warning and a non-isolated group's
    /CS to be ignored.
- D40 (after phase 16, 2026-12-25, at the user's request to add signature validation): digital signatures and
  document time stamps are validated as inert data by `Pdflib.Signatures.Get_Signatures` (ISO 32000-2 12.8),
  each part reported separately in a `Signature_Info`. Nothing is fetched: there is no network access and no
  document-originated I/O (5.1); revocation data and certificates come from the document or the caller.
  - Signatures are the signature fields (/FT /Sig, inherited) of /AcroForm /Fields whose /V is a dictionary, in
    field-tree order, at most 256; a /V that does not parse is reported as `Malformed` with a warning, and does
    not fail the call.
  - Integrity: /ByteRange must be four integers, the first range starting at 0, the second after the first and
    inside the file, and the gap between them exactly the /Contents hexadecimal string (else
    `Invalid_Byte_Range`); the ranges are hashed through the source in 64 KiB chunks, charged and cancellable.
    /SubFilter adbe.pkcs7.detached and ETSI.CAdES.detached: the CMS SignedData (`CryptoLib.CMS`, zero padding
    allowed) is verified with its first signer over the digest of the ranges (`Altered` when the signed digest
    differs, `Invalid_Signature` when the signature does not verify). adbe.pkcs7.sha1: the encapsulated content
    must be the SHA-1 digest of the ranges. adbe.x509.rsa_sha1: /Contents is an OCTET STRING holding a PKCS #1
    v1.5 SHA-1 signature, the signer's certificate the first of /Cert. ETSI.RFC3161: an RFC 3161 token
    (`CryptoLib.Timestamps`) whose imprint is the digest of the ranges, its authority's certificate required to
    carry the critical sole timeStamping extended key usage. The two legacy formats, and any SHA-1 digest, are
    reported as `Weak`; another /SubFilter is `Unsupported`. An Ed25519 signer must name SHA-512 (RFC 8419 3.1).
  - Coverage: `Whole_Document` when only white space follows the signed bytes, else `Earlier_Revision`.
  - Changes after signing (12.8.2.2, 12.8.2.4): the file up to the signed revision's end is opened as a second,
    read-only view and its cross-reference index compared with the document's. Every object added, replaced or
    freed is classified: cross-reference and object streams are structure; the catalog may change only
    /AcroForm and /DSS; a page only /Annots; an indirect array only by appended annotations or fields; objects
    reachable from /DSS are `Security_Data_Added`; new signature dictionaries `Signature_Added`, or
    `Timestamp_Added` for /DocTimeStamp or ETSI.RFC3161; fields and widgets `Form_Filled` (signature fields as
    signatures); other annotations `Annotations_Changed`; the appearance streams of changed annotations and
    objects that did not exist are neutral (only what references them can matter); a replaced signature
    dictionary, a freed object, a changed /Info or /Root and everything else `Other_Changes`. The certification
    signature's DocMDP /P (the signature /Perms /DocMDP names, or the only one with a DocMDP transform; 3 when
    there is none) then decides: security data and document time stamps always; form filling and signing from
    P 2; annotations at P 3; never `Other_Changes` or a field a FieldMDP transform or a signature field's /Lock
    locks (`Locked_Field_Changed`: All, Include or Exclude over full names and their descendants; signature
    fields are not locked against signing). An encrypted or repaired document, or one whose signed revision does
    not load, is `Not_Checked`; so is one whose changes would be permitted but include an object that repeats a
    key (D67).
  - Trust: a certification path from the signer (its certificate found in the SignedData or the pool by issuer
    and serial or key identifier) through the caller's certificates, the SignedData's and /DSS /Certs, to a
    trust anchor of the caller's `Trust_Store` (`CryptoLib.X509.Path_Building`), validated at the validation
    time (`CryptoLib.X509.Validation`, RSA keys of at least `Minimum_RSA_Bits`, 2048). No anchors: `Unknown`.
  - Revocation, for a trusted path only: each certificate below the anchor is checked against the CRLs and OCSP
    responses of the store, /DSS /CRLs and /OCSPs, the SignedData's CRLs and the signer's
    adbe-revocationInfoArchival attribute (the document's sources unless `Use_Document_Revocation` is False):
    `Revoked` as soon as one says so, `Good` when every certificate is covered, else `Unknown`.
  - Time: the signer's signingTime, else /M; a signature time stamp (the unsigned timeStampToken attribute, its
    imprint over the signature value) is verified like a document time stamp, with its own integrity and trust,
    and its time is then the signing time. The validation time is that signing time by default
    (`Time_Policy`), else the current time or a time the caller gives.
  - Not done: public-key security handlers, fetching revocation data or certificates, ETSI long-term policies,
    and comparing a signature's appearance with what it signs. `Signature_Present` is emitted as information.
  - Tests: D40-01..08 (`Pdflib.Testing.Test_Signatures`) on documents the test signer
    (`Pdflib.Testing.Signing`) builds in incremental updates: a test PKI encoded in DER there and signed with
    CryptoLib (Ed25519 keys derived from fixed labels, one RSA key generated once with
    `CryptoLib.RSA.Generate_Keypair`), CMS values and tokens likewise; no external tool. An unsigned field (01);
    an approval signature's integrity, coverage, names, time, trust with and without anchors and against another
    root (02); a wrong digest, a flipped signature bit, a changed signed byte, a byte range not starting at 0,
    an unknown format (03); CAdES, RSA PKCS #1, adbe.pkcs7.sha1, adbe.x509.rsa_sha1 and document time stamps
    (04); a signature time stamp (05); revocation from the store's CRL and from the archived CRL, and with the
    document's data ignored (06); form filling, signing, document time stamps, /DSS, annotations, page content
    and FieldMDP All under approval and DocMDP P 1 and 2, and two signatures (07); undecodable values, a
    non-hexadecimal /Contents, a missing /ByteRange and a field cycle (08). The RSA documents were checked with
    Poppler's pdfsig 24.02.0: valid, invalid with the flipped bit, CAdES valid, and "not total document signed"
    after a form fill (pdfsig does not read adbe.x509.rsa_sha1). OpenSSL 3.0 cannot make or check Ed25519 CMS.
- D41 (after phase 16, 2026-12-25, at the user's request to save a PDF viewer's marks into PDF files; amends the
  plan's §2 "never write a new revision" and the §1 deferral of incremental save): `Pdflib.Annotation_Copies.Write`
  emits a copy of an open document with one appended incremental update (ISO 32000-1 7.5.6) that adds highlight
  and note annotations. It writes no file and never touches the source: the caller receives the original bytes,
  unchanged, through a callback in 64 KiB chunks, and then the update, and stores them where it chooses.
  - Refused with `Unsupported_Feature`: encrypted documents (new strings would need encrypting), documents opened
    with repair and documents whose cross-reference data was reconstructed (their newest revision cannot be
    extended faithfully). `Invalid_State` for an untracked source; `IO_Error` when the source changed, checked
    before building and after copying.
  - The update holds, from the trailer's /Size on, each annotation and, for a highlight, its appearance, followed
    by every touched page dictionary written again under its own number and generation with the new annotations
    appended to a direct /Annots array (an indirect /Annots array is read and inlined, so an array shared between
    pages is never changed). A newest revision ending with a cross-reference stream gets an uncompressed stream
    (/W [1 4 2], 8 offset bytes past 4 GiB), otherwise a classic table; the trailer carries /Size, /Root, /Info,
    /ID and /Prev, the last being the offset after the final "startxref" of the source.
  - Highlights: /Rect is the bounds of the quads, /QuadPoints run upper left, upper right, lower left, lower right
    per quad, and /AP /N is a Form XObject that fills the quads in Multiply blend mode. Notes are /Text
    annotations with a 20-point /Rect centred on the anchor, /Name /Comment and /F 28 (Print, NoZoom, NoRotate).
    Both carry /C, /F, /P and, when given, /Contents and /NM as UTF-16BE text strings and /M as a UTC date.
    Coordinates arrive in canonical page space and are mapped with the page's `From_Canonical`.
  - Strings are written in hexadecimal and names escape irregular bytes; reals have at most five decimals, and a
    magnitude of 1.0E12 or more fails. The update is built in memory first, bounded by 64 MiB and charged to the
    operation, so a refusal emits nothing.
  - Evidence (D41-01..05): classic and stream sources reopen strictly with three annotations and their contents,
    rotated pages with a crop box map back to the given canonical rectangles, a copy of a copy chains two
    updates, and every refusal emits nothing. During development the copies were read by MuPDF 1.23 (mutool:
    both annotations, `clean` without complaint) and rendered by Poppler 24.02 with the highlight and note icon.
- D42 (after phase 16, 2026-12-25, at the user's request to fill in forms in a PDF viewer; extends D41 and amends
  the "read only" statement of `Pdflib.Forms`): `Forms.Get_Widgets` reads the shown widget annotations of a page
  with the terminal field each belongs to, and `Annotation_Copies.Write` takes new field values that go into the
  same appended update as the annotations. Nothing is calculated, formatted, validated or run: a fill sets
  stored values only.
  - Get_Widgets: each /Annots entry with /Subtype /Widget that is neither Hidden nor NoView and has a /Rect of
    four bounded numbers is read with its position, its rectangle in canonical space, and from it up through
    /Parent (at most Outline_Depth steps) the fully qualified name and the inheritable /FT, /Ff, /V, /Opt, /MaxLen
    and /Q. Button widgets give their first normal appearance state other than Off and their /AS; choice widgets
    give their /Opt entries (a string, or an export and display pair). A password field's value is withheld. A
    widget whose chain carries no /T is left out.
  - Fills name a terminal field by the name Get_Fields and Get_Widgets give, in UTF-8. The fields are found by
    walking /AcroForm /Fields as Get_Fields does. A text field gets /V as a UTF-16BE text string, no longer than
    /MaxLen; a choice field gets /V as the option's export value, which must be one of /Opt unless the field
    takes typed text (Edit); a check box or radio button gets /V as the state name and each of its widgets /AS:
    the state when the widget's normal appearances have it, else Off. Off clears a button; a state no widget
    has is refused. Read-only, password, signature and push-button fields are refused with Invalid_Argument; a
    field or widget that is a direct object, with Unsupported_Feature. Every changed dictionary is written again
    under its own number and generation, keeping its other entries.
  - Text and choice widgets get a new /AP /N: a Form XObject over [0 0 width height] of the widget's /Rect with a
    /Tx marked-content section, clipped one point inside, setting the value in Helvetica (one non-embedded
    Type 1 font object with WinAnsiEncoding per update) at the /DA size and fill colour (g, rg or k; size 0:
    12 down to 4 to fit a single line, 10 for several), aligned by /Q with Helvetica's widths; multiline fields
    break at line ends and at spaces to fit. A character WinAnsiEncoding cannot hold is shown as '?', and then,
    as for a widget turned by /MK /R or of an unusable size (whose appearance is removed instead), the form
    dictionary gets /NeedAppearances true so that readers build their own: the indirect form dictionary is
    written again, or else the catalog with its direct one.
  - Evidence (D42-01..06): the widgets of a page with text, check box, radio, combo, read-only, password,
    signature and hidden widgets; classic and stream updates whose values, states and appearances read back
    strictly and whose page draws in Strict mode; NeedAppearances through a direct and an indirect form
    dictionary; refusals that emit nothing; annotations and fields in one update.
- D43 (after phase 16, 2026-12-25, at the user's request to save attachments from a PDF viewer; amends the
  "recognize presence; never extract" rule for attachments): `Pdflib.Attachments.Get_Attachments` lists the
  document's attached files and `Read_Attachment` decodes one of them for the caller. Nothing is opened,
  launched, written or interpreted, /CheckSum is not checked, and the presence reports of `Navigation` and
  `Annotations` are unchanged.
  - Listing: the /EmbeddedFiles name tree of the catalog's /Names (read whole, in tree order, by the new
    `Internal.Name_Trees.Read_Names`, under the same visit-once, depth and entry-budget rules as lookups; a key
    that is not a string or an odd /Names array is Invalid_Document), then the catalog's /AF array, then each
    page's FileAttachment annotations with /FS. A file specification reached twice by reference is listed once;
    at most 1 024 are listed (more is Resource_Limit_Exceeded). A specification is a string (an external file
    name, not readable) or a dictionary: the name is /UF, else /F, else the tree key; the description /Desc, else
    the annotation's /Contents; the embedded file stream is /EF /UF, else /EF /F, and its /Subtype gives the
    media type and /Params /Size and /ModDate the stated size and date. A FileAttachment annotation's /Rect, when
    it is four bounded numbers, is given in the page's canonical space; a file listed earlier by the same
    reference takes the first annotation's page and place.
  - Reading: the listing is walked again and the Index-th embedded stream decoded through `Filters.Decode_Stream`
    with the query's profile, so Decoded_Stream_Bytes bounds an attachment; the bytes go to the caller's callback
    in parts of 64 KiB. An index past the list or an attachment without /EF is Invalid_Argument.
  - Evidence (D43-01..03): a tree entry with a hex-encoded stream and its parameters, an external file, an
    associated file, an annotation file and a shared specification listed once; decoded and raw bytes and the
    refusals; malformed and cyclic trees.
- D44 (after phase 16, 2026-12-25, at the user's request to save a PDF viewer's drawings; extends D41):
  `Annotation_Copies.Write` also adds ink, rectangle, ellipse, free text and line markups, in the same appended
  update and under the same refusals as highlights and notes.
  - Ink markups are /Ink annotations with an /InkList of up to 256 strokes and 8 192 points in all, each stroke
    of at least two points; /Rect is their bounds widened by half the line width and a point. Rectangles and
    ellipses are /Square and /Circle annotations over a box of 1 to 14 400 points each way; free text markups
    are /FreeText annotations over such a box with a /DA of Helvetica at 4 to 72 points in the markup's colour.
    Lines are /Line annotations whose /L holds both ends in default user space, at least a point apart one way
    and at most 14 400 points apart both ways, with /LE [/None /OpenArrow] when the markup asks for an
    arrowhead. Ink, squares, circles and lines carry /C and /BS /W with a line width of 0.25 to 12 points.
  - Each gets an /AP /N Form XObject drawn in canonical page space, its /BBox the extent there and its /Matrix
    the page's `From_Canonical`, so /Rect is the extent's bounds in default user space: ink as stroked lines with
    round caps and joins, a square as a rectangle stroked half a line width inside, a circle as four Bézier
    curves inside the box, a line as one stroked segment with, for an arrow, two sides three line widths and
    four points long at half a radian from it, and free text as the D42 text appearance of the box's width and height (one Helvetica
    font object per update; a character WinAnsiEncoding cannot hold is shown as '?').
  - An ink markup may be a marker, as a highlighter pen draws: its annotation carries /CA 0.5 and its
    appearance sets an ExtGState of /BM /Multiply first, so the page's text shows through the stroke where a
    reader draws the appearance and where it builds its own. A marker of any other kind is refused.
  - Polygons are /Polygon annotations whose /Vertices hold three or more corners in default user space, the
    same limits as one ink stroke, drawn as a closed stroked outline with /C and /BS /W. Stamps are /Stamp
    annotations over a box like a rectangle's, with /C, their text as /Contents and, when the text names a
    standard stamp ignoring case and spaces (Approved, Draft, Confidential, NotApproved and the others of ISO
    32000-2 table 184), that /Name; the appearance frames the box half a line width inside and centres the text
    in Helvetica as large as fits, from 4 to 72 points. A stamp without text is refused.
  - Evidence (D44-06): a triangle and an Approved stamp reopen strictly with /Vertices, /Name /Approved and
    appearances; the page draws the triangle's three sides with a hollow inside, the stamp's frame and its text;
    a polygon of two corners and a stamp without text are refused.
  - Evidence (D44-05): a marker across a black square on a white page reopens strictly with /CA 0.5 and
    /BM /Multiply; its page draws the stroke yellow over white and the square still black; a marker line is
    refused.
  - Evidence (D44-01..04): an upright and a turned page whose copies reopen strictly with the four annotations,
    their rectangles in canonical space and their appearances, and whose pages draw in Strict mode with the
    stroke, both shapes' sides, hollow insides and the text where they were placed; refused drawings emit
    nothing; an arrowed line on a turned page with /L in default space, its extent with the head, and the
    shaft and head drawn.
- D45 (after phase 16, 2026-12-26, at the user's request to change a PDF viewer's existing annotations; extends
  D41): `Annotation_Copies.Write` also takes edits to annotations already in the document, named by page and by
  position in the page's /Annots as `Pdflib.Annotations` reports it, in the same appended update.
  - Remove writes the page dictionary again without the annotation's reference, and without its /Popup's when
    that is indirect; the objects themselves stay in the file, unreferenced. Replace_Contents writes the
    annotation dictionary again under its own object number with every entry but /Contents copied and the new
    text as a PDF text string; empty text drops /Contents. A /FreeText annotation also loses its /AP, so that
    readers draw the new text from its /DA, as Poppler and MuPDF do.
  - Refused with Invalid_Argument, emitting nothing: a position past the end of /Annots, the same annotation
    named twice, a /Widget or /Popup annotation, removing an annotation whose /F has the Locked bit (8),
    replacing the text of one whose /F has the LockedContents bit (10), and text that is not UTF-8 or longer
    than 65 536 bytes. An annotation written directly into /Annots is Unsupported_Feature.
  - Evidence (D45-01): a square with a pop-up removed and a free text given new text, with a note added, reopen
    strictly as the link, the free text with its new text, its /DA and no appearance, the unchanged locked note
    and the added note, the original bytes first.
  - Evidence (D45-02): each refusal above emits nothing; a note whose contents are locked can still be removed.
- D46 (after phase 16, 2026-12-26, at the user's request to move, resize and recolour a PDF viewer's existing
  annotations; extends D45): an edit can also give an annotation a new frame or colour. Keep_Contents leaves
  /Contents as it is; Reframe and Recolour also apply with Replace_Contents and are ignored with Remove.
  - Reframe takes the new rectangle in canonical page space, as `Pdflib.Annotations` reports rectangles, and
    writes its bounds in default space as /Rect. /QuadPoints, /Vertices, /L, /CL and /InkList are mapped as x and
    y pairs by the scale and offset that take the old /Rect to the new one, and /RD as margins by the scale
    alone. /AP stays, since readers fit an appearance to /Rect.
  - Recolour writes /C as DeviceRGB and drops /AP, so readers draw the annotation again in its new colour. Only
    /Text, /Line, /Square, /Circle, /Polygon, /PolyLine, /Highlight, /Underline, /Squiggly, /StrikeOut, /Ink and
    /Caret can be recoloured: readers draw these from their entries.
  - Refused with Invalid_Argument, emitting nothing: Keep_Contents with neither change, a frame that is not
    finite, beyond 10^6 or less than a point wide or high, either change to an annotation whose /F has the Locked
    bit (8), and recolouring any other kind. A point array written as an indirect object is Unsupported_Feature.
  - Evidence (D46-01): a recoloured square moved and widened, with its margins scaled and its appearance gone,
    moved ink keeping its appearance, and a moved highlight with new text and its quads following, reopen
    strictly with the new rectangles in canonical space, the original bytes first.
  - Evidence (D46-02): each refusal above emits nothing.
- D47 (after phase 16, 2026-12-26, at the user's request to reorder, delete and merge pages in a PDF viewer):
  `Pdflib.Page_Copies.Write` emits a complete new document whose pages are chosen pages of one or two open
  documents, in the order given. Like D41 it writes no file and never changes a source; unlike D41 it writes a
  whole new document rather than an update, since leaving pages out or reordering them cannot be appended
  faithfully.
  - Each chosen page is copied with every object it reaches through references, renumbered from 3 with
    generation 0; 1 is the new catalog and 2 the single page tree node. Objects in object streams are written as
    ordinary objects; streams keep their dictionaries and their encoded data byte for byte, with a direct
    /Length. Object and cross-reference streams themselves are not reached and not written.
  - A page's /Parent is the new page tree, and the /Resources, /MediaBox, /CropBox and /Rotate it inherits are
    written into it. A reference to a page that is not chosen, to a page tree node or to the catalog is written
    as null, so links and annotation /P entries to left-out pages go nowhere. Outlines, named destinations and
    page labels follow D48; the structure tree and /Info are not carried over.
  - The /AcroForm of the first source with one is kept without /XFA and /SigFlags, its /Fields the fields of
    both sources; fields on left-out pages remain as fields without a page.
  - The output is PDF 1.7 with a classic cross-reference table. Encrypted sources are Unsupported_Feature
    (repaired and reconstructed sources were too, until D58); untracked or closed sources Invalid_State; a
    changed source IO_Error. Refused with Invalid_Argument, emitting nothing: no pages, more than 10 000, a page
    outside its document and a page chosen twice. The same document given twice counts as one. More than
    500 000 objects is Resource_Limit_Exceeded.
  - Evidence (D47-01): pages 3 and 1 of three reopen strictly with their widths, the inherited box and font
    written in, only their content streams, a note from an object stream, and the link to page 2 null.
  - Evidence (D47-02): three pages from two documents, and two pages of one document given twice, reopen
    strictly in order with their annotations.
  - Evidence (D47-03): each refusal above emits nothing.
- D48 (after phase 16, 2026-12-26, at the user's request to turn pages and keep outlines and page labels when
  pages are reordered, left out or merged): D47 copies also carry turns and navigation.
  - A choice's `Turn` adds clockwise quarter turns to its page's /Rotate, inherited or its own; the page's new
    /Rotate replaces the old one.
  - Each new page keeps its source's label (/S, /P and its number in its range, ISO 32000-2 12.4.2); /PageLabels
    is written with one range per run of pages whose labels follow each other. A page from a source without
    labels is labelled with its page number there in decimal; no /PageLabels is written when no source has one.
  - The outline of each source is read depth first, each item once and at most 100 000 items in all. An item
    stays when its /Dest, or the /D of its GoTo action, is a copied page, a named destination or not a page,
    when its action is of another kind, or when an item below it stays; the rest go. Items keep /Title, /Dest,
    /A, /C, /F and whether they are open; /Count is computed again. A merged source's items follow the first's
    at the top level.
  - The first source's /Names /Dests tree and its /Dests dictionary are kept, with destinations on left-out pages
    null; the second source's named destinations are kept only when the first has none.
  - Evidence (D48-01): pages 3, 2 and 1 turned 0, 180 and 90 degrees reopen with rotations 0, 270 and 90, labels
    A-5, ii and i, and the whole outline pointing at the new pages; pages 3 and 1 keep "One" and "Three" and the
    named destination; page 2 alone keeps only "Two" (a GoTo action); a merge labels a page without labels by
    its number; two copies of one outline both stay. MuPDF 1.23 shows the outlines and rotations and Poppler
    24.02 reads both copies without errors.
- D49 (after phase 16, 2026-12-26, at the user's request to crop pages and edit the outline in a PDF viewer): D47
  copies can also crop pages and replace the outline.
  - A choice with `Cropped` writes its `Crop` as the page's /CropBox, in default user space before any turn,
    replacing the page's own or inherited one; readers clip it to the media box. A box that is not finite, is
    beyond a million units or is empty is Invalid_Argument.
  - With `Replace_Outline`, the given entries replace every source's outline; none are read. Each entry has a
    title (UTF-16BE), a level at most one deeper than the entry before and at most 32, whether it is open, and
    the position in the chosen pages of its page, written as /Dest [page /XYZ null null null], or none. More than
    100 000 entries, a title over 1 000 characters, a level skipped or a page beyond the chosen ones is
    Invalid_Argument, emitting nothing. An empty outline leaves the copy without /Outlines.
  - Evidence (D49-01): two cropped pages, one turned to 180 degrees, reopen with the crop box and sizes 50 by
    70, an uncropped page keeps 100 by 100; a three-entry outline with a non-ASCII title and an entry without a
    page reads back in order with its pages; an empty one leaves none; an empty box, a skipped level and an
    entry beyond the pages emit nothing. MuPDF 1.23 and Poppler 24.02 show the same boxes, sizes and outline.
- D50 (after phase 16, 2026-12-26, at the user's request that a PDF viewer's translated stamps keep their standard
  name): a D44 stamp markup can give its /Name in `Stamp_Name`, for stamp text in another language, such as
  GODKENDT for Approved. Empty keeps the D44 rule of taking it from the text; a name that is not one of the 14
  standard stamp names, spaces and case ignored, is Invalid_Argument.
  - Evidence (D44-06): a stamp reading GODKENDT with the name Approved is written with /Name/Approved beside one
    whose text is Approved; a name that is not standard emits nothing.
- D51 (after phase 16, 2026-12-26, at the user's request that a PDF viewer can check revocation online): when a
  D40 signature's path is trusted and its revocation is Unknown, `Signature_Info.Revocation_Sources` lists where
  the path's certificates say revocation data is: each certificate's first OCSP responder from its authority
  information access, with the OCSP request (no nonce) to send it, then its CRL distribution point URLs. Only
  http and https URLs of printable ASCII up to 2048 characters are listed, at most 16. pdflib still fetches
  nothing: the caller decides whether to go online, and adds what it fetches with `Add_CRL` or
  `Add_OCSP_Response` before validating again.
  - Evidence (D51-01): a signer whose certificate names an OCSP responder and a CRL location lists both, the
    OCSP one with a DER request; once the store's CRL covers the path, and when the path is not trusted, the
    list is empty.
- D52 (after phase 16, 2026-12-26, at the user's request that a PDF viewer can save marks into encrypted and
  repaired documents): the D41 update of an encrypted document encrypts what it adds with the document's own
  key, the inverse of D21 for each new or rewritten object: strings with the string method, streams with the
  default stream method, RC4 as is and AES-CBC after a fresh 16-byte IV from the operating system with PKCS#5
  padding; the trailer keeps /Encrypt and /ID, and the cross-reference stream stays in the clear. The source's
  encryption dictionary and key are reused, never changed. The update of a repaired document (D28) does not
  extend the broken cross-reference: it lists object 0 and every object the repair found, at the offsets and
  object-stream positions the repair found, together with the new ones, without /Prev, as a cross-reference
  stream when any listed object is in an object stream and otherwise in the source's form, with /Root the
  catalog the repair found and /Size above every listed number. A page tree rebuilt from loose page objects
  (D28 E) is still refused, since a table alone does not mend it. Unencrypted, unrepaired copies are unchanged.
  - Evidence (D52-01..04): a repaired file's copy has a complete table without /Prev and opens strictly with
    both annotations; with the catalog and page tree in an object stream, they are listed as members; RC4 128,
    AESV2 and AESV3 copies open with the user password, read the annotations' text back, draw the
    highlight's appearance, have no plain text in the update and keep /Encrypt. D52-04 is replaced by D53-01.
- D53 (after phase 16, 2026-12-26, at the user's request that the viewer's last save limits are lifted): the D52
  update of a document whose page list repair rebuilt from loose page objects (D28 E) also mends the tree. It
  adds one /Pages node whose /Kids are the rebuilt pages in their rebuilt order and whose /Count is their
  number, writes the catalog again with /Pages naming that node, and writes every page again with /Parent
  naming it and the Resources, MediaBox, CropBox and Rotate it inherited written on the page itself, its other
  entries and its annotations as D41 and D45 leave them. The old tree's objects stay in the file, unreachable.
  - Evidence (D53-01): a catalog naming a missing tree, and a page that inherits its MediaBox from a node the
    catalog never reaches, give a copy with the new node and the box on the page that opens strictly with both
    annotations, draws the highlight and keeps the page's size; without the box, or without the catalog
    naming the node, the test fails.
- D54 (after phase 16, 2026-12-27, at the user's request that a PDF viewer plays a document's embedded sound and
  video; amends the "multimedia" prohibition of the plan's §1 and §11 for decoding only): `Pdflib.Media.Get_Media`
  lists the sound and video the document's annotations name and `Read_Media` decodes one entry's embedded data
  for the caller. Nothing is played, launched, fetched or interpreted; what the bytes hold is the caller's to
  decode, and the presence reports of `Navigation` and `Annotations` are unchanged.
  - Listing, page by page in annotation order, at most 1 024 entries (more is Resource_Limit_Exceeded), every
    annotation and rendition looked at counted against the name-tree entry budget:
    - Screen: the first rendition action (/S /Rendition with /R) of /A, then of /AA under PO, PV, PC, PI, E, X,
      D, U, Fo and Bl, whose rendition names a clip. A media rendition (/S /MR) gives its /C; a selector
      rendition (/S /SR) tries its /R renditions in order; a media clip section (/S /MCS) follows /D; a media
      clip data dictionary (/S /MCD with /D) gives /CT as the MIME type, /N as the name and /D as the file
      specification. Chains end after 8 steps, so a rendition or section naming itself lists nothing.
    - Movie: /Movie /F as the file specification.
    - Sound: the /Sound stream when /R is a rate of 1 to 1 000 000; /C (1 to 8, default 1), /B (1 to 32,
      default 8), /E (Raw, Signed, muLaw, ALaw) and whether /CO names a compression, which is not decoded.
    - RichMedia: one entry per key of /RichMediaContent /Assets, read whole as a name tree, named by its key.
  - A file specification that is a string, or a dictionary without an /EF /UF or /EF /F stream, is not embedded
    and gives its name as the location; an embedded stream gives its /Subtype as the MIME type when there was
    no /CT, and /Params /Size. The name is the clip's /N, else the file name, else the annotation's /T. The
    annotation's /Rect is placed in canonical page space as for attachments, and /Contents is the description.
  - Evidence (D54-01..03): a selector rendition that skips a clip without data, an external movie, a turned
    page's Sound annotation with its format and canonical place, a RichMedia asset and a clip section reached
    through /AA are listed with their names, types and locations; the clip, the hex-encoded samples and the
    asset decode, and an external or missing entry is Invalid_Argument; a selector rendition and a clip section
    that name themselves list nothing.
- D55 (after phase 16, 2026-12-28, at the user's request that a PDF viewer redacts documents; amends the plan's
  deferral of PDF authoring and editing for redacted copies only): `Pdflib.Page_Copies.Redactions.Write` emits a
  complete new document of every page of an open document in which what lies under given areas is removed, not covered,
  and each area is painted black. The source is never changed and the library writes no file.
  - Input: 1 to 10 000 areas, each a page and a finite, non-empty box in canonical page space; anything else is
    Invalid_Argument. An encrypted document is Unsupported_Feature, as for page copies; a repaired one is redacted
    as the repair read it (D58).
  - Each page with areas is compiled strictly, without annotations, with a log of what it drew: each glyph with
    its operator's place in the decoded content (the page's contents, concatenated, or a form's stream), the
    string's position in a TJ array, the code's bytes, its box and its displacement; each image, form, inline
    image and object that optional content hides; and each BDC or DP whose inline properties hold /ActualText,
    /Alt or /E. A page whose compile is incomplete is Unsupported_Feature, since what it shows could not all be
    found.
  - Glyphs whose box meets an area are removed from their operator, which is written again as TJ (', " as T*
    with Tw and Tc first) with a number in each removed glyph's place that keeps the text after it where it was.
    An image drawn by the page itself whose box meets an area is decoded and written again as 8-bit DeviceRGB,
    each pixel whose centre falls in an area black, with its soft or decoded mask as /SMask; a stencil or an image
    that cannot be decoded is removed whole. Images in forms, inline images that meet an area and hidden objects
    on the page are removed whole. The marked-content operators with text become /Span BMC (DP: nothing).
  - The page gets a new content stream: q, the edited content, Q, then the areas filled black in default user
    space; its /Resources is a copy without the XObjects nothing draws any more and with the redacted images;
    /Thumb, /Metadata, /PieceInfo, /B and /SeparationInfo are dropped. A form with something removed is written
    again with its own resources pruned likewise; a form drawn on several pages loses what it lost on any.
  - Annotations whose /Rect meets an area, or that have no usable /Rect, are removed with their pop-ups; a field
    all of whose widgets were removed loses /V, /DV and /RV.
  - The copy is written by the page copier, with these objects in place of the source's (new ones numbered from
    the top of the number range down): only objects reachable from the kept pages, outline and form are in it,
    so the old content of a redacted page, and what only it used, is not. New streams are FlateDecode through
    zlib's streaming compressor.
  - Not looked into: glyphs that Type3 glyph procedures and patterns draw, the text of named marked-content
    properties, and vector graphics, which are painted over.
  - Evidence (D55-01..02): a page's secret words in a Tj and a TJ, an ActualText span, a note over them and the
    left half of an image are absent from the copy, compressed streams included, while the other words stay
    where they were, the other note is kept and the image's right pixels keep their values; no areas, a page
    outside the document and an empty box are Invalid_Argument with nothing emitted.
- D56 (after phase 16, 2026-12-28, at the user's request that a PDF viewer makes files smaller; amends the plan's
  deferral of PDF authoring and editing for smaller copies only): `Pdflib.Page_Copies.Compactions.Write` emits a
  complete new document of every page of an open document that takes less space. The source is never changed and
  the library writes no file.
  - An encrypted document is Unsupported_Feature, as for page copies; a repaired one is made smaller as the repair
    read it (D58).
  - The copy is written by the page copier, so only objects reachable from the pages, outline and form are in it.
  - Every stream with no filter, or FlateDecode alone, and at least 64 bytes long, other than cross-reference,
    object and metadata streams and streams with external data, is decoded and compressed again at zlib's best
    level; the new data takes its place, without /DecodeParms, when it is more than 16 bytes shorter.
  - With Reduce_Images (the default), every page is compiled strictly with the D55 log, and each image the page or
    a form on it draws is given the least resolution it is drawn at anywhere: its pixels over the length of its
    placed edges, at 72 points an inch. An image drawn everywhere at more than 1.5 times Resolution (default 150
    pixels per inch) is scaled to Resolution by averaging, when it has 8 bits per sample in a device, calibrated or
    ICC colour space, no /ImageMask or /Mask, a soft mask without /Matte if any, only filters pdflib decodes in
    full, and decodes without naive CMYK or a skipped profile. It is written as 8-bit DeviceGray (every pixel
    gray) or DeviceRGB, as JPEG at Quality (default 75) when it was JPEG or the JPEG is under half the Flate data,
    otherwise Flate, and only when that is shorter than its data was; its soft mask is kept as it is. When a page
    cannot be read in full no image is scaled, since how finely that page draws them is not known. Images drawn
    only in patterns, glyphs or annotation appearances are not scaled.
  - The Report counts the streams compressed again and the images scaled.
  - Evidence (D56-01..02): an uncompressed page with an unused object, a 400 by 400 image drawn at 288 pixels per
    inch and an 8 by 8 image drawn large becomes a copy under a tenth of its size without the unused object, the
    large image scaled to 208 by 208 and the small one kept, rendering within 12 levels inside both images;
    keeping images, the copy is still under half the size and the large image keeps its 400 by 400 pixels.
- D57 (after phase 16, 2026-12-28, at the user's request that a PDF viewer signs documents; amends the plan's
  deferral of digital signature creation for signed copies only): the `Write` of `Pdflib.Annotation_Copies` that
  takes a `Signature_Request` signs the copy in the same incremental update as its annotations, values and edits.
  The source is never changed, the library writes no file, and it keeps neither the bundle nor its password once
  Write returns; the private key is scrubbed when the call ends.
  - The signer's PKCS#12 bundle is opened with its password through CryptoLib. Its key signs: RSA with PKCS#1
    v1.5 and SHA-256, ECDSA P-256 with SHA-256, P-384 with SHA-384, P-521 with SHA-512, and Ed25519 with SHA-512
    as the digest (RFC 8419, ISO/TS 32002). The certificate whose public key is the key's is the signer's; the
    others are carried as well. A bundle that does not open, has no key or no certificate for it is
    Invalid_Argument; another kind of key is Unsupported_Feature.
  - The update adds an invisible signature field and widget on page 1 (/FT /Sig, /Rect [0 0 0 0], /F 132), named
    as asked or the first SignatureN the form does not use, and joins it to the form's /Fields with /SigFlags 3,
    making a form when there is none. Its signature dictionary is /Filter /Adobe.PPKLite, /SubFilter
    /adbe.pkcs7.detached, with /M, the signer's common name as /Name and the given /Reason and /Location.
  - /Contents is reserved as zeros and /ByteRange as ten-digit numbers; once the update is complete they are
    filled in: the range is every byte of the copy but /Contents with its delimiters, and /Contents is a DER CMS
    SignedData without content, whose signer is named by issuer and serial number and whose signed attributes are
    the content type, the message digest of the range, the signing time and the ESS signing certificate v2.
  - An encrypted document is signed since D60: the update's strings are encrypted with the document's own key
    (D52) and the /Contents placeholder is written as it is, never through the encrypting output, so it stays
    in the clear as §7.6.2 requires. A form whose /Fields is not an array is Unsupported_Feature.
  - Evidence (D57-01..03): copies signed with RSA, P-256, P-384 and Ed25519 bundles made with CryptoLib read
    through Pdflib.Signatures as one intact signature covering the whole copy, with the digest, field, signer,
    reason and place given, the source's bytes unchanged in front; a changed byte reads as altered. A second
    signature in a later copy covers it and leaves the first intact over its earlier revision, each under the
    first free name, in a form that keeps its text field. A wrong password, no bundle, a bad time, a name with a
    period, a name the form uses and an encrypted document are refused. Poppler 24.02's pdfsig reads the RSA,
    P-256 and P-384 signatures as valid and OpenSSL 3.0 verifies the P-256 one; neither can check Ed25519 in CMS.
- D58 (after phase 16, 2026-12-28, at the user's request that a PDF viewer arranges, redacts and makes smaller
  repaired documents too): `Pdflib.Page_Copies.Write` (D47), `Pdflib.Page_Copies.Redactions.Write` (D55) and
  `Pdflib.Page_Copies.Compactions.Write` (D56) accept documents that opened with repair (D28), including those
  whose cross-reference was reconstructed by scanning and whose page list was rebuilt from loose page objects.
  Encrypted documents are still Unsupported_Feature.
  - A repaired document is copied as the repair read it: each object as the repaired cross-reference finds it,
    each stream with the data up to the end the repair found and that length as its /Length, and each page with
    the /Resources, /MediaBox, /CropBox and /Rotate it was read with, under the new document's single page tree.
    Since these writers emit a complete new document with its own cross-reference table, the copy opens without
    repair; what the repair could not recover is not in it.
  - Evidence (D58-01): two pages whose content streams declare wrong lengths, behind a startxref that points
    nowhere, copied in reverse order, open strictly and draw both pages in full in the new order.
  - Evidence (D58-02): a page that repair found loose, inheriting its MediaBox from a node the catalog does not
    reach, is copied at that size and opens strictly.
  - Evidence (D58-03): a redacted copy and a smaller copy of the damaged document open strictly; the redacted
    area is black and the other pages are as they were.
- D59 (after phase 16, 2026-12-28, at the user's request that a PDF viewer inserts blank pages): a
  `Page_Choice` of `Pdflib.Page_Copies.Write` (D47) with `Blank` set is a new empty page of `Size` points in
  place of a source page; `Source`, `Page`, `Turn` and the crop are unused. Each side must lie from `Min_Blank`
  (3, ISO 32000-2 Annex C) to `Max_Blank` (14 400) points, or the call is Invalid_Argument and emits nothing.
  - A blank page is written after the copied objects as `<</Type/Page/Parent 2 0 R/Resources<<>>/MediaBox[0 0
    w h]>>`: no content, nothing inherited. Its label, when the copy has labels, is its own page number in
    decimal; outline items and destinations keep pointing at the copied pages, wherever the blank pages put
    them.
  - Evidence (D59-01): blank pages between and after copied pages have their sizes, draw nothing and take their
    places' labels while the outline follows the copied pages; a blank page 2 points wide is refused.
- D60 (after phase 16, 2026-12-30, at the user's request that a PDF viewer edits encrypted documents and adds
  passwords; amends D47, D55, D56 and D57): page copies, redacted copies and smaller copies accept encrypted
  sources, and any of them can be protected with a password.
  - An encrypted source is copied as it was decrypted: strings arrive decrypted from the resolver, and a stream
    that is not copied byte for byte is read whole with `Filters.Read_Encoded`, which decrypts it with the method
    its source gives it, so its /Filter chain and /DecodeParms stay as they were. Such a stream is bounded by the
    profile's `Encoded_Stream_Bytes`. A stream naming a crypt filter of its own in /Filter is Unsupported_Feature,
    since writing the filter would leave the new document to decrypt data that is no longer encrypted. The
    source's encryption dictionary and /ID are not carried over.
  - `Pdflib.Security.Protection` holds a user password, an owner password (empty for the user's) and the
    permissions the user password gives; the `Write` calls take it as `Protect`. A set protection encrypts the
    new document with the standard security handler, V 5 R 6 (ISO 32000-2 §7.6.4.4): a random 32-byte file key
    from the operating system, /U and /UE by Algorithm 8, /O and /OE by Algorithm 9 and /Perms by Algorithm 10,
    with Algorithm 2.B as authentication uses it and passwords prepared the same way (SASLprep, UTF-8, at most
    127 bytes). /StdCF is /AESV3 for streams and strings, metadata included; /P has the reserved bits set as
    Table 22 requires. Every string and stream of every object is encrypted with the file key under a random IV;
    the encryption dictionary is written last, as the highest object, in the clear. The trailer names it and
    gives /ID as two copies of the 16 random salt bytes ending /U. The catalog declares Adobe extension level 8
    over PDF 1.7, the level that brought AES-256. Each write makes a new key, so two copies differ.
  - A protection is not inherited: a copy of an encrypted source without one is written in the clear, and the
    caller decides whether that is allowed (pdflib reports permissions and does not enforce them, D24).
    `Protection` keeps its passwords on the heap and wipes them when cleared or finalized; the security handler
    wipes the prepared passwords, intermediate keys and its file key as before.
  - Evidence (D60-01..06): RC4 40-bit, AES-128 and AES-256 sources are copied with their streams and notes
    decrypted and draw as before; a protected copy of two sources does not open without a password or with a
    wrong one, opens with the user password with exactly the permissions given and no owner access and with the
    owner password with owner access, and holds no stream in the clear; an empty user password opens for anyone
    with the permissions given; a cleared protection writes in the clear; two protected copies differ and, given
    no owner password, the user password opens with owner access; encrypted sources are signed with their own
    key, the signature intact with its reason and place decrypted and the reason not in the clear; encrypted
    sources are redacted and made smaller, plain and protected; a stream with its own crypt filter is refused.
    On 2026-12-30 a protected copy from D60-02 was read by three other readers: poppler 24.02's pdfinfo refused
    it without a password and reported AES-256 with print and notes allowed and copy and change not, MuPDF's
    mutool drew its three pages and showed its note and contents decrypted, and Ghostscript read it without error.
- D61 (after phase 16, 2026-12-30, at the user's request for headers, footers, page and Bates numbers and
  watermarks as other PDF editors stamp them; amends D47 and D59): `Page_Copies.Write` takes a `Stamping`, up to
  `Max_Stamps` lines of text drawn on every page of the new document, blank pages too.
  - A stamp is Helvetica in WinAnsiEncoding, not embedded, as the form appearances of D42 are; text with a
    character that encoding cannot hold, longer than `Max_Stamp_Text` characters, a size outside
    `Min_Stamp_Size .. Max_Stamp_Size` (0.0 only across the page, for as large as fits), or a grey or opacity
    outside 0.0 .. 1.0 is Invalid_Argument. In the text {page} is the page's position in the new document,
    {pages} their count and {bates} `Bates_Start` plus the position less one, with zeros up to `Bates_Digits`.
  - The stamp is placed on the page as it is shown: its crop box (or the choice's new one) clipped to the media
    box, turned by its /Rotate plus the choice's turn. A corner or edge stamp's baseline is a margin of 36 points,
    or an eighth of the shorter side when that is less, from the edges, a top one a further 0.72 of its size down;
    UserUnit scales sizes and the margin back to points. Across the page the text runs along the diagonal from
    lower left to upper right, its middle on the page's middle, at 0.8 of the diagonal or a third of the shorter
    side when no size is given.
  - Each stamped page gets a form XObject of the stamps (its own /Resources: the shared font and, for faded
    stamps, an /ExtGState per stamp with /ca and /CA), named in its /XObject resources by a name they do not use
    (PdflibStamp, then PdflibStamp1 and on). Its /Contents becomes an array: a shared stream "q", the page's own
    streams, and a stream "Q q matrix cm /Name Do Q" whose matrix maps the shown page to default user space, so a
    page whose content leaves the graphics state changed is stamped as placed. The page's /Resources are written
    into it with the stamp added, as is the /XObject dictionary within. Stamps are numbered after each source's
    copied objects; a stamped protected copy encrypts them with the rest (D60).
  - Evidence (D61-01..05): page and Bates numbers on each of four pages, one of them blank, every page keeping
    its text and the page with an XObject named PdflibStamp using PdflibStamp1; a footer and a header at the
    bottom middle and top right of a page whose content leaves the scale doubled, of a page with /Rotate 90 and
    of one turned in the copy; a watermark along the diagonal at a slope of a half on a page twice as wide as
    tall, faded through /G1 with /ca 0.3; stamps in a protected copy not in the clear and read with the
    password; each rule of Page_Stamp and Max_Stamps refused, and Latin-1 text accepted. Without the "Q" that
    restores the page's graphics state the copy no longer draws, and without the turn the footer of a turned
    page is misplaced.
- D62 (after phase 16, 2026-12-30, at the user's request to exchange comments with other PDF readers): a new
  public package `Pdflib.Annotation_Exchange` writes and reads XFDF (ISO 19444-1) and FDF (ISO 32000-1 §12.7.8)
  files of the annotations `Annotation_Copies` adds (D41, D44 and after), and `Annotation_Copies.Is_Valid` tells
  whether a markup is one `Annotation_Copies.Write` takes.
  - The files hold each page's default user space, a page by its zero-based number; markups are in canonical
    page space, moved through each page's descriptor as `Annotation_Copies` moves them. Highlight quads run from
    the upper left as /QuadPoints do; a note is a 20-point square around its anchor; drawings take their
    `Drawings.Bounds` as rectangle; widths, a marker's opacity 0.5, a line's ends and /LE, a polygon's vertices,
    a free text's default appearance and a standard stamp's name are written as both formats name them. XFDF is
    UTF-8 with the five XML characters escaped and the document named in f href; FDF has one catalog object,
    one object per annotation, text strings as literals for printable ASCII and otherwise UTF-16BE, and a trailer
    without a cross-reference table. Nothing is read from or written to a file: the caller gives bytes and
    receives them through Emit.
  - Read tells the formats apart by their first bytes after a UTF-8 byte order mark and white space ("%FDF" or
    "<"), takes at most `Max_Exchange_Bytes`, and refuses UTF-16 and XML declaring another encoding with
    Unsupported_Feature. XML is read without a DTD: a document type with an internal subset, an undefined
    entity, a character reference outside Unicode scalars, broken UTF-8, a root other than xfdf or unbalanced
    tags is Invalid_Document; namespaces prefixes are dropped, comments, processing instructions and CDATA
    sections are handled, and children other than contents, inklist/gesture, vertices and defaultappearance
    (pop-ups, rich text) are ignored. FDF is read with the PDF lexer and parser over the bytes: every "N G obj"
    in file order and the trailer, stream data skipped by a direct /Length or to its "endstream", the catalog
    from /Root or the first object with /FDF, annotations by reference or direct.
  - Annotations of other kinds, on pages the document lacks, with geometry `Annotation_Copies` would refuse or
    past `Max_Markups` are counted as skipped. Widths are brought into 0.25 .. 12 and font sizes into 4 .. 72;
    grey and CMYK colours become RGB; a date keeps its first 14 digits, taken as UTC; an opacity below 0.99 makes
    ink a marker; an arrow only at a line's start swaps its ends; a stamp with a standard name and no text shows
    its name with spaces (Not Approved).
  - Evidence (D62-01..06): one annotation of every kind on a plain and a turned page written to XFDF and to FDF
    and read back as written, colours to a 255th and points to a hundredth, with the turned page's points in
    default user space and text outside ASCII in UTF-16BE; a foreign XFDF with a byte order mark, comments, rich
    text, a pop-up, references, a caret, a page the document lacks, an arrow at the start and a stamp by name;
    a foreign FDF with objects out of order, a stream, grey and CMYK colours, a widget and a width past 12; each
    refusal above; and markups read from XFDF written into a copy by `Annotation_Copies.Write`. Reading without
    moving points into canonical space fails the round trips, as does reading quads in the file's order.
- D63 (after phase 16, 2026-12-30, at the user's request that exported comments include the document's own):
  `Annotation_Exchange.Document_Markups` reads a document's own annotations of the kinds `Write` writes as
  markups in canonical page space, page by page in /Annots order, with `Annotation_Copies` edits applied as
  `Annotation_Copies.Write` applies them to a copy.
  - Each annotation dictionary is read by the routine that reads FDF annotations (D62), its entries resolved
    through the document, on its own page. A free text without /C takes its colour from the "rg" or "g" of its
    /DA, as copies write it.
  - A removed annotation is left out; a replaced text and colour are taken; a reframed one has its points
    moved and stretched from its rectangle to the new frame, each axis on its own. Pop-ups, links and form
    widgets are no comments and are not counted; other kinds, geometry `Write` refuses and annotations past
    `Max_Markups` are counted as skipped.
  - An edit on a page the document lacks, or more than `Max_Edits`, is Invalid_Argument; a closed document is
    Invalid_State; an annotation that cannot be resolved ends the call with its status and no markups.
  - Evidence (D63-01): a copy with one annotation of every kind on a plain and a turned page gives them back as
    written; removing, recolouring, reframing and retexting annotations on page 1 is applied; an edit past
    the pages, a closed document and a document without annotations behave as above. Reading without moving
    points into canonical space fails the round trip, and keeping the old rectangle fails the reframe.
- D64 (after phase 16, 2026-12-30, at the user's request that stamps take other alphabets than Latin):
  `Stamping.Font_File` names a TrueType font file; when it is set, every stamp is drawn in that font, embedded
  whole, instead of Helvetica, so the text may hold any character the font has.
  - The font is embedded as a Type 0 font with Identity-H encoding: a CIDFontType2 descendant with
    /CIDToGIDMap /Identity and widths for the glyphs used, a descriptor with the font's box and metrics, the
    program as /FontFile2 and a ToUnicode map from each glyph used to its character, so the text extracts.
  - The text is drawn as glyph numbers in the order given, each character its cmap glyph: no shaping, no
    reordering. A caller that wants Arabic joined or a right-to-left line shown so passes the text in display
    order, already shaped; {page}, {pages} and {bates} become digits, which the font must have too.
  - A file that is missing, larger than `Max_Stamp_Font`, not a font or without TrueType outlines, and a
    character the font has no glyph for, is Unsupported_Feature. In a protected copy the font's streams and
    strings are encrypted with it.
  - Evidence (D64-01): a font with digits, omega and alef stamps two pages; the copy holds the Type 0 font, the
    glyphs in order and the widths used, and its text reads back as omega and alef. A letter the font lacks, a
    missing file and a file that is not a font are refused; a protected copy keeps the font encrypted. Drawing
    the glyphs in reverse fails the order check, and mapping every glyph to a space fails the read-back.
- D65 (after phase 16, 2026-12-30, at the user's request that comments and form values take other alphabets than
  Latin): `Annotation_Copies.Write` takes an `Appearance_Font`, a TrueType font file and a display function, and
  draws the appearances of new free texts, stamps and filled text and choice fields in that font, embedded in the
  update as D64 embeds a stamp font (`Internal.Embedded_Fonts`, which D64's copies now use too).
  - The text is laid out as before (D42), lines broken in reading order; each line is then passed to the display
    function, when given, and drawn as the glyphs it returns. /Contents, /DA and field values keep the text as
    given, so other readers read it in reading order.
  - The font's objects are numbered when the update first draws text and written after everything else, with the
    widths and ToUnicode entries of the glyphs drawn. A character the font lacks is left out of the drawing; a
    filled field with one is marked for other readers to draw again (/NeedAppearances), as one WinAnsi cannot hold
    is in Helvetica.
  - A font file that is missing, larger than `Max_Font_File`, not a font or without TrueType outlines is
    Unsupported_Feature, and nothing is emitted.
  - Evidence (D65-01): a text field, a free text and a stamp in a font with digits, omega and alef, with a display
    function that reverses each line: the copy holds the font, the field's value, the free text and the stamp are
    drawn reversed, the field keeps its value in reading order, the choice field the font cannot draw asks for
    appearances, and the page draws strictly; a missing font is refused. Ignoring the display function fails the
    order checks, and leaving the font's objects out fails the drawing.
- D66 (after phase 16, 2026-12-31, at the user's request; deviates from the plan's §5 and §11, which prohibited
  type 4 functions): calculator functions are computed. Common PDF printers write one for every Separation
  colour (`{dup 0 mul exch dup 0 mul exch dup 0 mul exch 1 mul}`: this ink is that much black), and refusing it
  refused the whole page.
  - Why it is no script: the language of ISO 32000-2 §7.10.5 has 42 operators on numbers and truths, constants
    and forward conditionals. It has no names, definitions, strings, arrays, files or loops. `Internal.Calculators`
    compiles the text into steps of that closed table; another word is `Function_Invalid`. PostScript XObjects,
    JavaScript, actions and font programs' PostScript stay prohibited, with no option to change that.
  - Limits: 65,536 bytes of text, 4,096 steps and 32 nested blocks (`Limit_Exceeded` beyond them), 100 stack
    values (annex C). Steps jump forwards only, so a run is never longer than its program. One run is charged 1
    unit per 16 steps for each colour of an image or shading and each value of a soft mask it is run for.
  - Values: integers are 32 bits and become reals beyond that; reals stay within +/- 1.0E30. An undefined result
    (0 / 0, the logarithm or root of a negative number, idiv by 0) is 0 and never an exception; n / 0 is the
    largest magnitude. Division by zero is an error in PostScript, where readers differ; this keeps the page.
  - Faults (stack underflow or overflow, an operand of the wrong kind, too few or non-numeric results): the program
    is run at the low end, the middle and the high end of its Domain when it is read, and a fault there is
    `Function_Invalid`, Invalid_Document. A fault only elsewhere gives zeros, clipped to the Range. Values left
    under the results are ignored, as other readers do.
  - Evidence (D66-01, D66-02): every operator against values computed by hand, the conditionals, the limits and each
    fault; Separation, DeviceN, shading types 1 and 2, transfer and soft-mask functions drawn through one.
- D67 (2026-12-31, extends D28 at the user's decision): a dictionary that repeats a key. ISO 32000-1 §7.3.7
  forbids it and leaves its meaning undefined; some CAD programs write one all the same.
  - Opened with `Repair` (the default), the last value is used, with a warning
    (`duplicate_key_repaired`: object = the one that holds the dictionary, offset = the first repeated key,
    argument 1 = repeated entries), one for each dictionary, emitted where the object is read. This holds for
    objects in the file, members of object streams and scanned trailers. `Was_Repaired` is True when such an
    object was read while the document opened. Every value is parsed and charged, so limits hold.
  - With `Repair => False` it is `Duplicate_Key` and `Invalid_Document` as before. So it is in content streams,
    in a cross-reference section (which repair then rebuilds by scanning) and in FDF files.
  - Signatures: readers may differ in the value they take, so an object that repeats a key never counts as a
    permitted change: the result is `Not_Checked` where it would be `Permitted`.
  - Tests D67-01 (values, warnings, object streams, trailers, `Repair => False`) and D67-02 (signatures).
- D68 (2026-12-31, at the user's request for documents saved as Word and web pages that keep their look): the
  style of a page's fonts, and the run each glyph comes from, so a caller can write text in the fonts, sizes and
  colours it had.
  - `Display_Lists.Font_Count`, `Font_Name` and `Style` describe each font a list's glyphs use
    (`Text.Text_Cluster.Font`). The name is the /BaseFont (a Type0 font's descendant's) without a subset prefix
    (six capitals and a plus sign). `Font_Style` is Bold, Italic, Serif and Fixed_Pitch, as the dictionary says
    them: the FontDescriptor's Flags (FixedPitch, Serif, Italic, ForceBold), a FontWeight of 600 or more, a
    nonzero ItalicAngle, and words of the name (Bold, Italic, Oblique, Mono, Courier, the standard serif
    names). Nothing is measured from glyphs; a font without a descriptor is styled by its name alone.
  - The style is worked out once, when a font is loaded for a page, and kept in the list, so it costs nothing
    while text is extracted. A font that fails to load has the default style, all False.
  - `Text.Text_Cluster.Run` is the Text_Run command of the glyph's string, whose `Fill_Colour` and text size
    the caller reads with `Display_Lists.Element`; 0 when the string lies in a form, pattern or Type 3 glyph
    procedure, for which the list keeps no run.
  - Test D68-01 (flags, weight and names to styles, a subset prefix taken off, a glyph's run).
- D69 (2026-12-31, at the user's request for a layers panel in the viewer): the document's layers, and the
  user's choices of which to show.
  - `Layers.Get_Layers` lists the default configuration's presentation: /D /Order, each group at its nesting
    level (a sub-array after a group holds its children), and a labelled collection (a sub-array whose first
    element is a text string) as an entry without a group at the collection's level, its groups one level
    below. A group may be listed more than once. Without /Order every group of /OCProperties /OCGs is listed
    at level 0 in that order; groups /Order leaves out, and references that are no group of /OCGs, are not
    listed (ISO 32000-2 8.11.4.3). Each entry has the group's /Name, its state in /D (BaseState, ON, OFF with
    OFF winning), whether /D /Locked lists it, and the first /RBGroups entry that lists it. Usage
    application is not applied to these states. Limits: Most_Layers entries (Resource_Limit_Exceeded) and
    Max_Order_Depth nested arrays (Invalid_Document).
  - `Display_Lists.Build` takes `Layers`, an `Optional_Content.Layer_Choices` array of up to
    Max_Layer_Choices (group, on) pairs. A chosen group of /OCGs takes the chosen state in place of /D's and
    is left out of every usage application, so no event, zoom, user or language setting changes it; the
    later of two choices of a group wins, and other ids are ignored. Content is decided while the list is
    built, so a caller rebuilds a page after a change. Radio groups and locks are the caller's to enforce.
  - Tests D69-01 (order, labels, states, locks, radio groups, the fallback without /Order, depth and a
    malformed /D) and D69-02 (choices over /D and usage application, the later choice, printing).
- D70 (2026-12-31, at the user's request for flattening in the viewer): copies whose annotations and form fields
  are part of their pages.
  - `Page_Copies.Flattenings.Write` writes a new document of every page through `Write_Replacing`, so what
    nothing uses any more (the annotations taken off, their pop-ups, the form's field dictionaries) is left out.
  - On each page every annotation but a Link is taken off /Annots. One that is not Hidden (flag 2) or NoView
    (flag 6) and is no pop-up, with a normal appearance (/AP /N, or the stream of /N that /AS names), is drawn:
    the appearance becomes a form XObject of its own (/Type /XObject /Subtype /Form, its /BBox, /Matrix,
    /Resources and /Group, its data decoded and compressed again with Flate, since many appearances leave out
    /Subtype), and the page draws it with the matrix that fits its bounding box, transformed by its /Matrix, to
    the annotation's /Rect (ISO 32000-2 12.5.5). Annotations without a usable /Rect or /BBox, or of no area, are
    taken off undrawn. An annotation without an appearance stream is drawn from the appearance pdflib makes from
    its entries (D18, D21), in default user space; a state dictionary without the /AS state draws nothing, and
    Invisible (flag 1) hides an annotation of a subtype pdflib does not know, as on screen. An annotation with
    /OC is drawn inside `/OC /PdflibOCn BDC ... EMC`, its group named in the page's /Properties, so its layer
    still shows or hides it. NoZoom and NoRotate cannot be kept: the drawing is part of the page.
  - The page's content becomes [q, its streams, Q and the drawings], so its own content is drawn as before and
    cannot change the appearances' graphics state; its resources are written on the page with the appearances
    named PdflibFlat1, PdflibFlat2 and so on.
  - The catalog's /AcroForm is left out (the private `Drop_Form` of `Write_Replacing`): the fields are part of
    the pages and can no longer be filled in. A signature's appearance stays drawn, but the copy is a new file,
    so no signature in it is valid. The report counts the annotations taken off, those drawn, the widgets among
    them, and whether a form was left out.
  - Tests D70-01 (an appearance without /Subtype turned by its matrix, a text field, a check box by /AS, a hidden
    annotation, a pop-up and a link; the form left out), D70-02 (a page without annotations) and D70-03 (a
    Square drawn from its entries; an annotation in a layer that is off stays hidden).
- D71 (2026-12-31, found with D70): page copies keep the documents' layers. `Page_Copies.Write` and every writer
  built on it (merged, split, arranged, redacted, smaller, stamped and flattened copies) left out the catalog's
  /OCProperties, so a copy showed every layer, those that were off too. Now each source's /OCProperties is read
  with /OCGs, /D and the arrays of /D resolved, and the groups it names are copied.
  - One source: its /OCProperties is written as it is, /Configs included.
  - Several: /OCGs, and /D's /ON, /OFF, /Order, /RBGroups and /Locked, are joined in source order; /D's other
    entries come from the first source with layers, and /Configs is left out. A later source whose /BaseState
    differs from the first's lists its groups not named otherwise in /OFF (base OFF) or /ON (base ON), so every
    group starts as in its own document. A source without /Order has its /OCGs listed in its place.
  - Test D71-01 (a copy, and two documents of different base states merged).
- D72 (2026-12-31): a copy of a document can start with the user's layer choices (D69). `Annotation_Copies.Write`
  takes `Layers`; with any choice, and a catalog that has /OCProperties, its update writes the catalog again
  naming a new /OCProperties object.
  - The new object keeps the old one's entries but /D. Its /D keeps the old /D's entries but /ON, /OFF and /AS.
  - /ON is the old /ON without the groups chosen off, then the groups of /OCGs chosen on; /OFF the same the
    other way round. /AS keeps each usage entry with its /OCGs leaving out the chosen groups, so usage
    application cannot change them again for viewing, printing or exporting: chosen groups start as chosen in
    every intent, as `Display_Lists.Build` shows them with the choices.
  - Choices of objects that are no group of /OCGs are ignored; a document without /OCProperties keeps none,
    and the copy is still written. With choices, the markups, fills and edits may all be empty. A choice for a
    group already in the state chosen still writes the new object.
  - The source's bytes come first, unchanged, as for every copy (D41).
  - Test D72-01 (a copy with layer choices renders, viewed and printed, as the source with the choices; a
    document without layers gets no /OCProperties).
- D73 (2026-12-31): pictures on the pages of a page copy, such as a logo or a scanned signature. `Stamping`
  takes `Pictures`: each an encoded image Imagelib decodes, a page position (0 for every page), a box on the
  page as shown in points from its lower left corner, and an opacity.
  - Each picture is decoded once, turned upright as its orientation says, and scaled down to at most
    `Max_Picture_Side` pixels a side; its RGB samples are written once as a FlateDecode image XObject, with a
    DeviceGray /SMask of its alpha when any pixel is not opaque (ISO 32000-2 11.6.5.3). A picture without a
    mask still keeps the number after its image, written as a null object.
  - The stamp's form (D61) names each picture of its page among its /XObject resources as PdflibPictureN and
    draws it after the text stamps, fitted to its box with its proportions kept and centred, faded through an
    /ExtGState /ca when its opacity is below 1. The form is in the shown page's space, so a box in points is
    divided by the page's user unit.
  - Refused with Invalid_Argument: more than `Max_Stamp_Pictures` pictures, data that is empty, larger than
    `Max_Picture_Bytes` or does not decode, a page position past the pages, a box with a side not above 0 or a
    coordinate past `Max_Picture_Point`, an opacity outside 0 .. 1. A decode that runs out of memory gives
    Resource_Limit_Exceeded.
  - Tests D73-01 (a picture on its page only, fitted and transparent where it is; a faded one on every page,
    one of them turned by /Rotate) and D73-02 (refusals).
- D74 (2026-12-31): linearized copies, for fast web view (ISO 32000-2 Annex F). `Linearized_Copies.Write` hands
  the caller a new PDF of an open document as it now reads, laid out so that a reader fetching it over a network
  can show the first page before the rest arrives.
  - The objects are those the catalog, the trailer's /Info and the pages reach, renumbered; what nothing reaches
    and older revisions are left out. Objects in object streams are written as ordinary objects and stream data
    is copied byte for byte with its filters, so the copy holds no object or cross-reference streams. A page
    carries the /Resources, /MediaBox, /CropBox and /Rotate it inherited, and page tree nodes drop them.
  - What a page uses is what its dictionary reaches without its /Parent, stopping at pages, page tree nodes and
    the catalog. In order: the header; the linearization dictionary, its /L, /H, /E and /T written in ten digits;
    the first page's cross-reference section, whose trailer has /Size, /Root, /Info, /ID and /Prev; the catalog;
    the primary hint stream; the first page and everything it uses; each later page with what only it uses; what
    several later pages use; what no page uses; the main cross-reference section from object 0, whose trailer has
    only /Size. The last startxref gives the first page's section. The later pages, the shared and the other
    objects are numbered from 1, then the linearization dictionary, the catalog, the hint stream and the first
    page's objects.
  - The hint stream holds the page offset hint table (F.4.1) and, at /S, the shared object hint table (F.4.2),
    offsets in both given as if the hint stream were not there. The first page's objects are the first shared
    entries and every shared object a group of its own; a later page lists the first page's and the shared
    objects it uses. Content stream offsets are 0 and their lengths the pages' lengths, as qpdf writes them.
  - Refused: Invalid_State for a closed document, IO_Error when its file changed, Unsupported_Feature for one
    without pages, Invalid_Document for a page that is not a dictionary or values nested past 64 levels. An
    encrypted document was refused here until D75.
  - Tests D74-01 (three pages, one inheriting from the page tree and an image two pages share, an outline and the
    document information in an object stream: the dictionary's values, every cross-reference entry, /E and /T,
    the hint tables' first page and shared object, and the pages reading as before) and D74-02 (refusals).
    `tools/bin/linearize_pdf` writes such a copy of any file for other programs to check.
- D75 (2026-12-31, at the user's request for fast web view of protected documents; amends D74): linearized copies of
  encrypted documents, in the clear or protected. `Linearized_Copies.Write` takes `Protect`, as the other copies do.
  - An encrypted source is copied as it was decrypted, as D60 copies one: strings arrive decrypted from the
    resolver, and every stream is read whole with `Filters.Read_Encoded`, which decrypts it, so its /Filter chain and
    /DecodeParms stay as they were. A stream naming a crypt filter of its own is Unsupported_Feature. The source's
    encryption dictionary and /ID are not carried over. Without a protection the copy is written in the clear.
  - A set protection seals the copy as D60 seals one: revision 6, AES-256 under a new random file key, every string
    and stream encrypted, the hint stream too, whose /S counts in its decrypted bytes. Since revision 6 encrypts every
    object with the file key alone, renumbering the objects changes nothing. The encryption dictionary, in the clear,
    is the last object of the first page's cross-reference section and is written after the catalog, as Annex F
    places it among the document-level objects; the first page's trailer names it and gives /ID as two copies of the
    salt ending /U. The catalog declares Adobe extension level 8 beside its other extensions, and a header below PDF
    1.7 is raised to it.
  - Tests D75-01 (a source protected with AES-256 linearized in the clear, opening without a password with its
    content decrypted, and sealed again with other passwords: it opens with neither no password nor the source's,
    with the new user and owner passwords reads as before, its encryption dictionary before /E, its content and
    hint stream encrypted and its identifier new). D74-02 now covers the closed document only.
    `tools/bin/linearize_pdf INPUT OUTPUT [PASSWORD [USER OWNER]]` opens an encrypted file and can protect the copy.
