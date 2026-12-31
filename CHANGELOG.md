# Changelog

## 0.1.0-dev (unreleased; not release-ready, see docs/ROADMAP.md B7 and B8)

- Linearized copies of encrypted documents (SPECIFICATION D75): `Linearized_Copies.Write` decrypts them and
  takes `Protect`, sealing the copy with AES-256 as the other copies are.
- Linearized copies (SPECIFICATION D74): `Linearized_Copies.Write` writes a copy laid out for fast web view, so that
  a browser can show its first page before the rest has arrived, with the hint tables Annex F describes.
  `tools/bin/linearize_pdf` writes one of a file.
- Pictures on pages (SPECIFICATION D73): `Page_Copies.Stamping` takes `Pictures`, PNG, JPEG and the other
  formats Imagelib reads, each drawn in a box on one page or on every page of a copy, fitted with its
  proportions kept, its transparency kept, faded when asked.
- Copies with layer choices (SPECIFICATION D72): `Annotation_Copies.Write` takes `Layers`, and the copy starts
  with the chosen layers on or off when viewed, printed or exported, as `Display_Lists.Build` shows them.
- Flattened copies (SPECIFICATION D70): `Page_Copies.Flattenings.Write` writes a copy whose annotations and form
  fields are drawn into its pages, so they can no longer be changed; links stay and the form is left out.
  Annotations without appearance streams are drawn as pdflib shows them, and an annotation keeps its layer.
- Page copies keep layers (SPECIFICATION D71): merged, split, arranged, redacted, smaller, stamped and flattened
  copies left out the document's optional content settings and showed every layer. They now keep each
  document's layers and how they start.
- Layers (SPECIFICATION D69): `Layers.Get_Layers` lists a document's layers as its default configuration
  presents them, with nesting, labels, initial states, locks and radio groups, and `Display_Lists.Build` takes
  the user's choices of layers to show or hide.
- Font styles (SPECIFICATION D68): `Display_Lists.Font_Name` and `Style` tell a page's fonts apart by name,
  weight, slant, serif and fixed pitch, and `Text.Text_Cluster.Run` names the text run a glyph comes from, with
  its colour and size, so text can be written out in the look it had.
- Repeated keys (SPECIFICATION D67): a document whose dictionaries repeat a key opens, using the key's last value
  and reporting `Duplicate_Key_Repaired`; with `Repair => False` it is refused as before.
- Calculator functions (SPECIFICATION D66): type 4 functions, the small formulas many PDF printers write for
  their colours, are computed instead of refused, so pages with them are drawn. They are arithmetic from a closed
  table with fixed limits; scripts and PostScript are still never run.
- Comments and form values in any script (SPECIFICATION D65): `Annotation_Copies.Write` takes an `Appearance_Font`,
  a TrueType font embedded in the update and a function that puts each line in display order, for new free texts,
  stamps and filled fields.
- Reduced JPEG images (SPECIFICATION D26): `Display_Lists.Build` with `Image_Resolution` also decodes JPEG images
  at a half, a quarter or an eighth of their size where the page shows no more, so scanned and illustrated pages
  open faster and take less memory. `Image_Info.Reduced` tells which images were reduced.
- Images repeat few colours, which are now converted once and remembered while an image is decoded: images with
  an ICC profile or a tint transform decode several times faster, to the same pixels.
- Stamps in any script (SPECIFICATION D64): `Stamping.Font_File` names a TrueType font, embedded in the copy, in
  which headers, footers and watermarks are drawn, so their text may hold any character the font has.
- A document's own annotations (SPECIFICATION D63): `Annotation_Exchange.Document_Markups` reads them as markups,
  with a tab's edits applied, so a comments file can carry them too.
- Annotation exchange (SPECIFICATION D62): `Pdflib.Annotation_Exchange` writes XFDF and FDF files of the
  annotations `Annotation_Copies` adds and reads them back, so comments travel to and from other PDF readers;
  `Annotation_Copies.Is_Valid` tells whether a markup can be written.
- Stamped pages (SPECIFICATION D61): `Page_Copies.Write` takes a `Stamping` of up to 16 lines of Helvetica text
  for every page of the new document: headers and footers in the corners and edge middles, page numbers ({page},
  {pages}), Bates numbers ({bates}) and faded watermarks across the page, placed on the page as shown.
- Encrypted documents and passwords in new documents (SPECIFICATION D60): page copies, redacted copies, smaller
  copies and signed copies accept encrypted documents, copying them as they were decrypted. A
  `Pdflib.Security.Protection` given as `Protect` encrypts a new document with AES-256 (revision 6) under a new
  key, with a user password, an owner password and the permissions the user password gives.
- `Display_Lists.Build` with `Pictures => False` leaves out images, shadings and soft masks without decoding
  them: a list to read text from, built many times faster on scanned or illustrated pages.
- Shapes and clips that cover much of a page fill their inner pixels as one run: pages with many clips draw
  several times faster, with the same pixels.
- ada_quality evidence: the gate's last step writes `coverage/gcov-summary.txt` (`tools/evidence`, its own
  crate since it depends on ada_quality), which ada_quality's TST-03 reads; skipped on CI and wherever no
  ada_quality checkout is beside pdflib. 29 of 33 ada_quality indicators pass (B8).
- Refactoring for ada_quality's source indicators, behaviour unchanged: every subprogram at defined complexity 15
  or less and every source file at 1,000 lines or less, through subunits, named steps and generated data split
  into part packages (`share/ASSETS.md`); 32 of 33 indicators pass, the last being DEP-02 (B7).
- Phase 1: repository foundation, status/diagnostics/limits types, contexts, cancellation, checked
  arithmetic and reservation accounting.
- Phase 2: caller-authorized file and memory sources, lexer and typed object parser.
- Phase 3: byte-stream filters (Flate through native zlib, LZW, ASCIIHex, ASCII85, RunLength, TIFF/PNG
  predictors, chains), bounded and cancellable.
- Phase 4: classic and stream cross references, hybrid files, incremental revisions, no repair of damaged
  files (repair added later, SPECIFICATION D28); encrypted documents reported as Encrypted_Document.
- Phase 5: catalog, page tree, page geometry, Info metadata and dates, raw XMP.
- Phase 6: content compiler and immutable display lists for every ISO 32000 content operator.
- Phase 7: software path renderer with supersampled antialiasing, tiles bit-identical to whole renders.
- Phase 8: fonts (TrueType, CFF, OpenType CFF; Type 0/CID with predefined CMaps), encodings, the standard 14
  fonts through caller-supplied URW base35 substitutes, glyph rasterization with caller-bounded programs.
- Phase 9: text extraction with Unicode mapping, clusters, quads and heuristic reading order.
- Phase 10: raster images and inline images (DCT through native jpeglib, native CCITTFax, masks, decode
  arrays); JPX and JBIG2 reported as unsupported.
- Phase 11: colour spaces, functions (no Type 4), shadings, patterns, transparency groups, soft masks.
- Phase 12: destinations, outlines, page labels, links, annotations, form fields, optional content; all
  actions inert.
- Phase 13: search (case folding, NFC, white space, whole words) and selection (hit test, ranges).
- Phase 14: concurrent use from Ada tasks, shared image cache, exact cancellation points, tiles.
- Phase 15: fuzzing, directed robustness cases, 90 % coverage gate, file audit, reviewed corpus, banded
  whole-page rendering; TikZ's page-level `n` accepted with a warning (SPECIFICATION D11).
- Phase 16: public documentation complete (GNATdoc warning-free in public specs), quickstart example,
  third-party notices, release-manifest staging, release report.
- Shading types 1 (function-based) and 4–7 (free-form and lattice triangle meshes, Coons and tensor-product
  patches, with or without Function, Indexed vertex colours) for `sh` and shading patterns, patches subdivided
  adaptively; new limit `Shading_Pieces` (default 4,000,000 triangles and patch pieces per render pass);
  damaged mesh data drawn up to the damage in Best_Effort (SPECIFICATION D29).
- Mesh shading edges (types 4–7) and the Domain boundary of type 1 are antialiased on the render's sample
  grid; interior pixels are unchanged, shared triangle edges leave no seams, and the pinholes that cracks
  between patch pieces of different subdivision depth left are closed (SPECIFICATION D29).
- Coons and tensor patches are drawn as a uniform grid per patch whose cells share their grid points: no
  T-junctions inside a patch, so folded patches show no pinholes or crack lines, and where a patch folds the
  part with the larger v (then u) is on top, as ISO 32000-2 8.7.4.5.7 requires (SPECIFICATION D29).
- Diagnostics now fill their location fields: page, object number and generation of the object being
  parsed, decoded or run, the content operator, offsets local to that object, and per-code arguments
  (`docs/ERRORS.md`).
- Type3 glyphs are drawn: their glyph procedures run as content, with d0/d1 rules, the font's or the
  content's resources and Nested_Forms bounding nesting (SPECIFICATION D12).
- Type3 text in clipping modes 4–7 no longer fails: as the PDF Reference says, the rendering mode has
  no effect on Type3 text (modes 4–6 paint, mode 7 paints nothing, neither clips; SPECIFICATION D12).
- OpenType CFF2 programs (FontFile3 /OpenType) are drawn, at a variable font's default instance
  (SPECIFICATION D14).
- Embedded Type 1 fonts (FontFile) are drawn through textrender's new Type 1 reader; no PostScript is
  run (SPECIFICATION D13).
- Annotations without an appearance stream are drawn from their own entries when their look is
  geometric: Link borders, Square, Circle, Line, Polygon, PolyLine, Ink, Highlight, Underline,
  StrikeOut, Squiggly, and Widget backgrounds and borders. Text and icons are never synthesized
  (SPECIFICATION D18).
- ICCBased colour is converted through its profile: lut8, lut16 and lutAtoB lookup tables and the
  matrix/TRC and gray TRC models, version 2 and 4, to sRGB (relative colorimetric). Profiles that cannot
  be used fall back to the alternate as before, now with a warning (SPECIFICATION D17).
- Separation and DeviceN colour (up to 8 colorants) are drawn through their tint transforms (function
  types 0, 2 and 3) to the alternate space, flagged Approximate_Colour; /None makes no marks
  (SPECIFICATION D16). Type 0 functions accept up to 8 inputs and outputs.
- Bitmap-only fonts (EBLC/EBDT, CBLC/CBDT, sbix) are drawn: each glyph as an image, coverage bitmaps in
  the text's colour, PNG colour glyphs through a new bounded PNG decoder (SPECIFICATION D15).
- JPXDecode and JBIG2Decode images (SPECIFICATION D19), through the JPEG 2000 Part 1 and JBIG2 decoders
  added to jpeglib: JP2 colour specifications (enumerated, sYCC, ICC), palettes, cdef order and
  /SMaskInData 0/1/2 for JPX; /JBIG2Globals and the PDF bit sense for JBIG2. Tests compare every pixel with
  ffmpeg, ImageMagick (OpenJPEG) and, for JBIG2, with streams that Poppler and MuPDF decode identically.
- sbix JPEG and TIFF colour glyphs (SPECIFICATION D20): JPEG through the DCTDecode adapter, TIFF through
  imagelib (new dependency, with giflib), turned upright by its Orientation tag. The DCTDecode adapter now
  reports jpeglib's limit and unsupported-feature errors as such instead of as damaged data.
- Annotations without appearance stream whose look is text or an icon, and widgets that show a value, are
  drawn as an explicit simple fallback (SPECIFICATION D21, deviating from the plan at the user's
  decision): FreeText (DA font, wrapping, Q, RD, border and callouts), Line captions, note, caret,
  attachment and sound icons, Stamp labels, and text, comb, combo, list, check-box, radio and push-button
  widgets. Fonts come from /DR or are the standard 14 font the DA names, drawn from the caller's font
  directory; password values are never drawn; push-button icons, Redact and the other subtypes remain
  reported as missing. `Glyph_Missing` is also a warning for a character such text cannot encode.
- Rendering intents (SPECIFICATION D22): `ri`, ExtGState /RI and image /Intent choose an ICC profile's
  A2B0/A2B1/A2B2 table, with the ICC.1 fallbacks; absolute colorimetric keeps the media white point. The
  intent applies when colour paints.
- Output profiles (SPECIFICATION D23): new public package `Pdflib.Colour_Profiles`; `Render_Options.Output`
  renders to the device RGB of a caller's ICC display or output profile. The default is unchanged sRGB.
- JPX files (their first codestream) and the JBIG2 extended generic template, through jpeglib c063ae2.
- Encrypted documents (SPECIFICATION D24, deviating from the plan at the user's decision): the standard
  security handler, revisions 2 to 6, RC4 and AES. `Open_File` and `Open_Memory` take `Password`; new
  status `Password_Required`; new public package `Pdflib.Security` reports the cipher, key length,
  owner access and permissions, which are not enforced. cryptolib is a direct dependency (RC4 added
  upstream at def40e3). Classic cross-reference tables accept generation 65536 on free entries (as
  MuPDF writes for object 0), read as 65535.
- Repair of damaged files (SPECIFICATION D28, superseding D6 at the user's decision), on by default:
  `Open_File` and `Open_Memory` take `Repair : Boolean := True`, and `Documents.Was_Repaired` reports
  whether a repair was applied at open. Opening rebuilds the cross-reference index by bounded scanning
  when it cannot be loaded or its entries do not point at their objects (last definition wins, object
  stream members, trailers from `trailer` keywords and xref streams, encryption kept), reads offsets
  relative to a header found after offset 0, and rebuilds the page list from the page objects when the
  page tree is missing or broken. Streams whose /Length is wrong end at the `endstream` found by
  scanning. Best_Effort builds keep what truncated Flate or LZW data decoded to (page content up to its
  last complete operator, images padded with zero rows). New warnings `pdf.repair.xref_reconstructed`,
  `header_offset_applied`, `stream_length_repaired`, `page_tree_rebuilt`, `stream_truncated_kept`.
  `Repair => False` keeps the previous behaviour.
- NoZoom and NoRotate annotations (SPECIFICATION D25): NoZoom appearances keep their 72 dpi size at every
  resolution and NoRotate ones stay upright on rotated pages, both about the upper-left corner of /Rect;
  most Acrobat note icons now draw. `Display_Commands.Command` gains `Fixed_Size` and `Anchor`.
- Reduced-resolution JPEG 2000 (SPECIFICATION D26): `Display_Lists.Build` takes `Image_Resolution`, and a
  JPXDecode image without masks is then decoded at the lowest level that still covers its device pixels;
  `Rendering.Thumbnail_Resolution` gives the scale for thumbnails.
- DeviceCMYK through the document's output intent (SPECIFICATION D30), on by default: the first
  /OutputIntents entry whose /DestOutputProfile is a usable CMYK profile converts DeviceCMYK — also as
  the base of Indexed and patterns, the alternate of Separation and DeviceN, in images and shadings —
  to sRGB under the current rendering intent; DefaultCMYK still takes precedence. Such colour is no
  longer flagged `Approximate_Colour` and arrives in display lists as DeviceRGB. RGB and gray intents
  are ignored. An unusable profile is a warning and leaves the naive conversion. The profile is read
  once per document. `Display_Lists.Build` takes `Use_Output_Intent : Boolean := True`; False keeps the
  previous behaviour. A page's own /OutputIntents (PDF 2.0, not inherited) take precedence over the
  catalog's for that page and everything drawn on it; a page array without a usable CMYK profile falls
  back to the catalog's. Pages sharing a profile stream parse it once (up to 8 profile streams kept per
  document), and decoded images are cached per profile, so an image shared by pages with different
  intents is converted for each.
- JPEG 2000 memory (SPECIFICATION D27): JPXDecode now counts all its memory as operation work (the
  compressed copy, 2-byte sample planes filled tile by tile, and jpeglib's working memory, stated
  exactly by jpeglib 0050ac1, which also halves it with 32-bit tile planes). The default
  `Operation_Work_Bytes` is 1 GiB and `Total_Live_Bytes` 1.5 GiB (plan: 256 and 768 MiB), so JPEG 2000
  images up to the default `Image_Pixels` decode.
- CID fonts without an embedded program (CIDFontType0/2, Adobe-Japan1/GB1/CNS1/Korea1, or another ordering
  with /ToUnicode) are drawn with caller-supplied fonts: `Documents.Set_CJK_Font` names a TrueType/OpenType
  file or collection face per collection (`CJK_Collection`) and style (`CJK_Style`: Sans, Serif); glyphs through
  the Adobe-*-UCS2 map or /ToUnicode and the substitute's cmap, stretched to the PDF's widths, reported with
  Font_Substituted (SPECIFICATION D31). The `pdf_render` example reads `PDF_FONT_DIR` and
  `PDF_CJK_<COLLECTION>_<STYLE>`.
- CJK substitutes in vertical writing draw the substitute's vertical forms (GSUB `vrt2`, else `vert`,
  through textrender's new `Vertical_Glyph`), as MuPDF and Poppler do: brackets, 、。, small kana and ー
  take their vertical shapes. A CID font of another ordering (Adobe-Identity with /ToUnicode) now takes
  its collection from well-known family names in its names, then the script of its /ToUnicode values
  (Hangul, kana), then the catalog's /Lang, before the fixed order Japan1, GB1, CNS1, Korea1, so Chinese
  text is no longer drawn with a Japanese font merely because one is set (SPECIFICATION D31).
- CJK substitutes follow the language of the text: a marked-content /Lang (BDC with an inline or
  /Properties dictionary, nested, any tag) takes the place of the catalog's in choosing the collection of
  an Adobe-Identity font, per text-showing operation (one font resource drawn in a Japanese and a Chinese
  span uses each collection's font). Vertical forms come from the collection's OpenType language system
  (JAN, ZHS, ZHT, or ZHH for zh-HK/zh-MO, KOR) through textrender 11375a1. Family-name hints match whole
  tokens of the name (MS|Mincho, Koz|Min|Pr|6|N), so Osakana, Samsung, Booksong or Heidelberg hint nothing
  (SPECIFICATION D31, D31-06 to D31-08).
- CJK substitutes also take the language of the structure element that marked content belongs to (its
  /MCID through the page's or form's /StructParents and the /ParentTree; /Lang inherited along /P), over an
  enclosing span's, as ISO 32000-2 14.9.2.3 orders it. The Serif style is matched on whole name tokens
  (Booksong and Mingus are no longer serif), and the HY and IPA name prefixes no longer match all-capital
  words such as HYUNDAI or IPANEMA (SPECIFICATION D31, D31-06, D31-07).
- Coverage round: 42 new test routines raise line coverage of src/ (no exclusions). They found four
  defects, now fixed:
  - A damaged object behind a font's /BaseFont, /Widths, /W, /W2 or a descriptor's /Ascent left an
    error diagnostic while the font loaded with Success in Strict mode; the failure now propagates.
  - An image XObject with /OC failed as Unsupported_Feature even when visible; only an inline image
    with /OC is refused now, as documented.
  - An infinite or NaN argument raised Constraint_Error (a validity check) instead of returning
    Invalid_Argument: the region of `Text.Extract_Region`, the DPI of `Rendering.Render`,
    `Rendering.Page_Region` and `Pages.Pixel_Size`, the device matrix of `Rendering.Render_Tile` and
    `Render_Into`, and the `Image_Resolution` of `Display_Lists.Build`. They are tested with 'Valid.
- CJK substitutes: a form XObject or an annotation that is itself one content item (/StructParent) takes
  its structure element's language. Vertical forms that a font has only under `vert`, not under `vrt2`
  (Noto CJK's fullwidth colon), are drawn (textrender 3db6a70); textrender now matches HarfBuzz on every
  glyph compared. Language escapes in UTF-8 text strings are removed from the text, as in UTF-16BE ones
  (SPECIFICATION D31, D31-07, P15-03).
- Non-separable blend modes and transfer functions (SPECIFICATION D32): /BM Hue, Saturation, Color and
  Luminosity are composited on straight RGB (`Display_Commands.Blend_Mode` gains the four values), also as
  the first recognised name of a /BM array; /TR and /TR2 (TR2 first) with type 0, 2 or 3 functions of one
  input and one output, or an array of four (red, green, blue; the gray one unused on the RGB device), are
  applied in the output device's RGB after compositing and output-profile conversion, per pixel from the
  topmost fully opaque object (ISO 32000-2 11.7.5.2). `Display_Commands.Command` gains `Transfer`. Type 4
  transfer functions stay unsupported; OP/op, HT, BG and UCR are unchanged.
- Overprint is simulated: OP, op and OPM are no longer Unsupported_Feature. A page whose painting overprints is
  composited on CMYK and up to eight spot ink plates with the compatible overprint blend mode of ISO 32000-2
  11.7.4 and shown in RGB through the CMYK output intent (or naively), spot plates through their tint
  transform; other pages render as before. `Render_Options.Simulate_Overprint` (default True) turns it off,
  giving the knockout result; `Display_Commands.Command` gains `Ink`. The non-separable modes of D32 follow the CMYK rule of
  ISO 32000-2 11.3.5.3 on plates (spots Normal), and transfer functions apply to the RGB result of plate
  pages as on other pages (SPECIFICATION D33, D33-01..08).
- Overprint simulation follow-ups (SPECIFICATION D33): DeviceCMYK, ICCBased CMYK, Separation and DeviceN
  images put their own samples on the ink plates (their black and spot colorants kept apart, nonzero mode not
  applying to images); a page that overprints and draws such an image is compiled a second time with an extra
  plane per image, which the image cache keys apart (`Image_Cache.Key.Tints`) (D33-09). Shadings of every
  type in those spaces put their colour values on the plates too, by `sh` and as shading patterns (D33-10).
  A page may use 32 spot plates (was eight); the 33rd spot colorant is drawn through its alternate as before
  (D33-11). The transfer function of an object painting a tiling pattern applies only when every object of
  the pattern's cell is fully opaque too (ISO 32000-2 11.7.5.2; `Display_Data.Pattern.Opaque`).
- Search compares compatibility-equivalent text on request (`Search_Options.Normalize_NFKC`, UAX #15 NFKC for
  Unicode 17.0.0; with `Case_Fold` compatibility caseless matching, Unicode §3.13 D146): ligatures such as ﬁ,
  full-width and superscript forms, compatibility jamo and squared units such as ㎏ match their plain letters,
  every match keeping the original characters and quads. `Search_Options.Turkic_Folding` folds I to ı and İ (or
  I + U+0307) to i with `Case_Fold` (CaseFolding status T). Both off by default (SPECIFICATION D35, D35-01..05).
- The last colour and painting gaps (SPECIFICATION D37): type 0 functions with Order 3 interpolate as
  Catmull-Rom cubic splines (up to 4 inputs); unknown blend modes paint as Normal (a warning for a single
  unknown name); a shading pattern's /ExtGState is in effect while it paints; stencil masks paint with tiling
  and shading patterns; BG, BG2, UCR and UCR2 apply where RGB is converted to CMYK on the plates
  (`Display_Commands.Command.Black_Generation`); a page whose group is /CS /DeviceCMYK and that uses
  transparency blends on the CMYK plates, as Ghostscript and MuPDF do. None of these is reported as
  unsupported any more.
- More annotation appearances without an appearance stream (SPECIFICATION D38): Redact outlines in /C; push-button
  /MK /I icons arranged with the caption by /TP and placed by /IF; Screen /MK backgrounds and icons; Movie /Poster
  images; text-field values held in text streams; form text in Type3 and horizontal Type0 /DR fonts. 3D, RichMedia,
  Watermark, PrinterMark, TrapNet, Projection, unknown subtypes and a Movie without a poster stream stay
  reported as having no static appearance.
- Group colour spaces (SPECIFICATION D39): an isolated transparency group with /CS blends in its own gray, RGB or
  CMYK space, nested to any depth: gray groups convert their colours to gray, RGB and gray groups on the plates
  composite in RGB with their process plates converted at their end, CMYK groups on RGB pages composite on their
  own plates; a DeviceGray page group blends the page in gray. `Display_Commands.Command.Group_Space` carries the
  space. Calibrated and ICC group spaces blend in the matching device space (approximate); a non-isolated group's
  /CS is ignored as the standard says.
- Signature validation (SPECIFICATION D40): `Pdflib.Signatures.Get_Signatures` checks each signature and
  document time stamp: the /ByteRange and the CMS signature (adbe.pkcs7.detached, ETSI.CAdES.detached, the
  legacy adbe.pkcs7.sha1 and adbe.x509.rsa_sha1, reported as weak) or RFC 3161 token, signature time stamps,
  a certification path to anchors the caller trusts, offline revocation from the caller's and the document's
  CRLs and OCSP responses, and the changes later revisions make against DocMDP and FieldMDP. Nothing is fetched.
  `Diagnostics.Signature_Present` is now emitted.
- Annotation copies (SPECIFICATION D41): `Pdflib.Annotation_Copies.Write` hands the caller the original bytes of
  an open document followed by one incremental update that adds highlight and note annotations; encrypted and
  repaired documents are refused. pdflib still writes no file and never changes a source.
- Drawing copies (SPECIFICATION D44): `Annotation_Copies.Write` also adds ink, rectangle (/Square), ellipse
  (/Circle), free text and line annotations, a line optionally ending in an open arrowhead, with appearance
  streams in the same appended update. Ink may be a highlighter marker: half opaque, multiplied over the page. Polygons (/Polygon, /Vertices) and
  stamps (/Stamp with a standard /Name when the text names one) are added the same way.
- Annotation edits (SPECIFICATION D45): `Annotation_Copies.Write` also takes `Edits` that leave an annotation
  already in the document out of the copy, with its pop-up, or give it new /Contents; a free text loses its old
  appearance so readers draw the new text. Widgets, pop-ups and locked annotations are refused.
- Page copies (SPECIFICATION D47): `Pdflib.Page_Copies.Write` emits a new document made of chosen pages of one or
  two open documents, in any order, so pages can be reordered, left out or merged. Each page keeps every object
  it reaches and the attributes it inherits; references to left-out pages become null.
- Page turns and navigation in page copies (SPECIFICATION D48): a page choice can turn its page by quarter
  turns, and copies keep each page's label, the outline items whose pages are kept and the first source's named
  destinations.
- Sound and video (SPECIFICATION D54): `Pdflib.Media.Get_Media` lists the media clips of Screen annotations'
  rendition actions, Movie annotations, Sound annotations with their sample format and the assets of RichMedia
  annotations, with each annotation's place on its page; `Read_Media` decodes embedded data for the caller.
  Nothing is played, launched or fetched.
- Blank pages in page copies (SPECIFICATION D59): a page choice with `Blank` set is a new empty page of a given
  size, from 3 to 14 400 points a side, anywhere among the copied pages.
- Copies of repaired documents (SPECIFICATION D58): page copies, redacted copies and smaller copies accept
  documents that opened with repair, including a reconstructed cross-reference and a rebuilt page tree, and
  copy them as the repair read them; the copies open without repair. Encrypted documents are accepted since D60.
- Signed copies (SPECIFICATION D57): a `Write` of `Pdflib.Annotation_Copies` that takes a
  `Signature_Request` signs the copy in its update with the key of a PKCS#12 bundle: an invisible signature
  field on page 1 and a detached CMS SignedData over every byte but the signature, RSA, ECDSA or Ed25519.
- Smaller copies (SPECIFICATION D56): `Pdflib.Page_Copies.Compactions.Write` emits a new document without
  what nothing uses, with uncompressed and Flate streams compressed again at zlib's best level and, unless
  asked to keep them, images drawn finer than a given resolution scaled down to it.
- Redacted copies (SPECIFICATION D55): `Pdflib.Page_Copies.Redactions.Write` emits a new document in which
  the glyphs, image pixels, hidden objects, alternate text and annotations under given areas are removed rather
  than covered, the text around them kept in place, and each area painted black.
- Rebuilt page trees in copies (SPECIFICATION D53): when repair rebuilt the page list from loose page objects,
  the copy's update adds a new page tree node, points the catalog at it and writes every page under it with
  the attributes it inherited, so these documents can be copied with marks too.
- Copies of encrypted and repaired documents (SPECIFICATION D52): the update of an encrypted document is
  encrypted with its own key, and a repaired document's update lists every object without /Prev, so the copy
  opens without repair. A page tree rebuilt from loose page objects is still refused.
- Revocation sources (SPECIFICATION D51): a trusted signature whose revocation is unknown lists the OCSP
  responders, with the request to send each, and the CRL locations its certificates name. pdflib fetches
  nothing; a caller that goes online adds what it fetches to its trust store.
- Smooth ink (SPECIFICATION D44): an ink stroke's appearance curves through the midpoints between its points
  instead of joining them with straight lines.
- Stamp names for text in other languages (SPECIFICATION D50): a stamp markup's `Stamp_Name` gives its
  standard /Name, such as Approved, when its text is translated.
- Crop boxes and given outlines in page copies (SPECIFICATION D49): a page choice can give its page a new crop
  box, and `Write` can replace the outline with titled, levelled entries pointing at the new pages.
- Annotation frames and colours (SPECIFICATION D46): an edit can also move or resize an annotation already in the
  document, its points and margins following the new /Rect while its appearance is kept, or give it a new /C,
  dropping its appearance so readers draw it again. Locked annotations, and recolouring kinds whose look readers
  do not draw from their entries, are refused.
- Attachments (SPECIFICATION D43): `Pdflib.Attachments.Get_Attachments` lists the files attached through the
  /EmbeddedFiles name tree, /AF and FileAttachment annotations, with an annotation's place on its page;
  `Read_Attachment` decodes one for the caller.
  Nothing is opened or launched.
- Form fill copies (SPECIFICATION D42): `Forms.Get_Widgets` lists a page's widgets with their field's name,
  type, flags, value, button states and choice options; `Annotation_Copies.Write` takes field values that set
  /V, button /AS and a Helvetica appearance for text and choice fields in the same appended update.
- Word segmentation for whole-word search (SPECIFICATION D36): `Search_Options.Whole_Word` now accepts a match
  that starts and ends on a UAX #29 word boundary (Unicode 17.0.0, every line of WordBreakTest.txt passes) of
  the original page text and covers its characters wholly; runs of Thai, Lao, Khmer and Myanmar are divided
  into words as ICU 79.1's dictionary break engines do, with ICU's word lists (pinned in `share/data/icu`,
  1.47 MB compiled; boundaries equal ICU's on 20,107 test texts); Han and kana are a word per character,
  Katakana runs one word. "can't", "3.14" and "foo.bar" are now single words.
- Optional content decided completely (SPECIFICATION D34): visibility expressions (/VE with And, Or, Not,
  nested, cycles and a 32-level bound reported) and usage application of /D /AS for the View, Print and
  Export events with every category (View, Print, Export, Zoom, User, Language). New public package
  `Pdflib.Optional_Content` (`Usage_Settings`: event, zoom, user identifications, language, `Apply_Usage`),
  the `Optional_Content` field of `Rendering.Render_Options` and `Text.Extraction_Options`,
  `Display_Commands.Command.Visibility` and `Display_Lists.Is_Shown`. Display lists keep content whose
  visibility depends on these settings under a condition, so one list renders at any zoom; the zoom
  defaults to the render's scale (DPI / 72). `Optional_Content_Unsupported` is no longer produced with
  Unsupported_Feature.
