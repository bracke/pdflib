# Public API

Generated reference (HTML in `obj/docs/html`, checked warning-free in public specs by `check_all` lane P16-01):
`alr exec -- gnatdoc -P docs/public_docs.gpr --style leading --generate public --backend html -O obj/docs/html`.
A compiled walkthrough is `docs/QUICKSTART.md`. Public packages:

| Package | Purpose |
|---|---|
| `Pdflib` | `Byte`, `Byte_Array`, `Byte_Count`, `Status`, `Version`, opaque `Session_Handle` |
| `Pdflib.Limits` | `Limit_Profile`, `Default_Profile`, `Maximum_Profile`, `Validate` |
| `Pdflib.Diagnostics` | codes, severity, `Diagnostic`, `Diagnostic_List`, quality flags |
| `Pdflib.Contexts` | shared accounting context: `Create`, `Destroy`, live/peak/active queries |
| `Pdflib.Cancellation` | task-safe `Token`: `Request`, `Is_Requested`, `Reset` |
| `Pdflib.Geometry` | `Point`, `Rectangle`, `Matrix` (PDF convention), `Multiply` (first, then second), `Invert`, `Transform_Bounds` |
| `Pdflib.Pages` | `Count`, `Get` (`Page_Descriptor`: boxes, rotation, UserUnit, canonical size and transforms), `Device_Transform`, `Pixel_Size` |
| `Pdflib.Metadata` | `Get_Info` (text strings, dates, Trapped), `Parse_Date`, `Decode_Text`, raw `XMP`, `Effective_Version` |
| `Pdflib.Display_Commands` | typed display commands: paths, clips, forms, images, shadings, transparency groups and their blending spaces (D39), text runs, marked content; colours, stroke styles, blend modes, soft-mask and pattern references; `Command.Ink`, the plate colours of the overprint simulation (SPECIFICATION D33); `Command.Visibility`, the optional-content condition of a painting command (D34); `Command.Black_Generation`, its black-generation and undercolour-removal set (D37) |
| `Pdflib.Display_Lists` | `Build` (Strict / Best_Effort, intent View / Print, annotations on or off, `Image_Resolution` for reduced JPEG and JPEG 2000 decoding, `Use_Output_Intent` for DeviceCMYK through the document's CMYK output intent, on by default, D30), `Is_Complete`, `Length`, `Element`, `Segments`, `Dash_Lengths`, `Text_Bytes`, `Name`, `Image_Count`, `Image` (size, stencil, alpha, interpolation), `Visit`, `Is_Shown` (a command under `Optional_Content.Usage_Settings`, D34), `Clear`; snapshots survive `Close` |
| `Pdflib.Rendering` | `Render` (DPI), `Render_Tile` (device matrix + pixel rectangle), `Render_Into` (caller buffer and stride), `Thumbnail`, `Thumbnail_Resolution`, `Page_Transform`, `Page_Region`; `Surface` with `Pixel`, `Bytes`; formats RGBA8_Premultiplied/RGB8; antialiasing grids; `Render_Options.Output` output profile; `Render_Options.Simulate_Overprint` (default True, SPECIFICATION D33); `Render_Options.Optional_Content` usage settings (D34) |
| `Pdflib.Optional_Content` | `Usage_Settings` for optional-content usage application (D34): `Event` (From_Intent, View, Print, Export), `Zoom` (0.0: from the render's device matrix), `Users` (`User_Identity`: Individual / Title / Organisation and a name), `Language` (BCP 47), `Apply_Usage`; `Bounded_Text` with `To_Text` and `To_String`; `Layer_Choices` for the user's choices of layers to show or hide (D69) |
| `Pdflib.Layers` | `Get_Layers` (SPECIFICATION D69): the document's layers as its default configuration presents them, following /Order with nesting levels and labels, each with its name, initial state, /Locked and /RBGroups radio group; pass `Optional_Content.Layer_Choices` to `Display_Lists.Build` to show or hide them |
| `Pdflib.Colour_Profiles` | `Output_Profile`: `Load` (an RGB ICC profile for a `Rendering_Intent`), `No_Profile` (sRGB), `Is_Set`, `Intent`, `Convert` |
| `Pdflib.Navigation` | (all queries take an optional cancellation token) `Find_Destination`, `Get_Outline`, `Get_Page_Label`, `Get_Links` (canonical rects and quads), `Get_Features` (active content and attachments, never run); inert `Destination` and `Link_Target` values |
| `Pdflib.Annotations` | `Get_Annotations`: subtype, canonical rectangle, flags, text, appearance state, actions |
| `Pdflib.Forms` | `Get_Fields`: AcroForm hierarchy, inherited type/flags/values (passwords withheld), widget counts, signature presence; `Form_Info`; `Get_Widgets` (D42): a page's shown widgets with their field's name, type, flags, value, button states and choice options |
| `Pdflib.Signatures` | `Get_Signatures` (SPECIFICATION D40): per signature or document time stamp a `Signature_Info` with kind, /SubFilter format, digest and `Weak`, `Integrity`, `Coverage`, later revisions, `Modifications` and the `Changes` found against DocMDP /P and FieldMDP, `Trust` (and why not), `Revocation` and, for a trusted path with unknown revocation, the `Revocation_Sources` to fetch it from (D51), the signature time stamp's integrity and trust, signing and validation time and their source, signer, issuer, reason, location; `Trust_Store` (`Add_Trust_Anchor`, `Add_Certificate`, `Add_CRL`, `Add_OCSP_Response`, DER; `Empty_Store`); `Validation_Options` (validation time policy or a given time, `Use_Document_Revocation`, `Minimum_RSA_Bits`). Nothing is fetched by pdflib |
| `Pdflib.Media` | `Get_Media` (SPECIFICATION D54): sound and video named by Screen rendition actions, Movie, Sound and RichMedia annotations, with kind, name, MIME type, place, embedded or external location and a Sound annotation's sample format; `Read_Media` decodes embedded data through a caller's callback; nothing is played, launched or fetched |
| `Pdflib.Attachments` | `Get_Attachments` (SPECIFICATION D43): attached files from /EmbeddedFiles, /AF and FileAttachment annotations with name, description, media type, stated size and date; `Read_Attachment` decodes one through a caller's callback; nothing is opened or launched |
| `Pdflib.Page_Copies` | `Write` (SPECIFICATION D47): emits a new document of chosen pages of one or two open documents, in the order given, through a caller's callback; encrypted documents refused, repaired ones accepted (D58); no file I/O, never the source. Pages can be turned (`Turn`, D48) or cropped (`Crop`, D49), new empty pages put among them (`Blank`, D59), labels, outline and named destinations follow the pages, `Outline` can replace the outline (D49), and `Stamp` draws text (D61) and pictures (`Pictures`, D73) on the pages |
| `Pdflib.Page_Copies.Compactions` | `Write` (SPECIFICATION D56): emits a smaller new document of every page of an open document: what nothing uses left out, streams compressed again at zlib's best level, and images drawn finer than a given resolution scaled down to it (JPEG or Flate) unless `Keep_Images`; a `Report` of what changed; encrypted documents refused, repaired ones accepted (D58); no file I/O, never the source |
| `Pdflib.Page_Copies.Flattenings` | `Write` (SPECIFICATION D70): emits a copy of every page with each annotation other than a link drawn into the page from its normal appearance and taken off, and the interactive form left out; `Report` counts what was taken off and drawn |
| `Pdflib.Linearized_Copies` | `Write` (SPECIFICATION D74, D75): emits a linearized copy of an open document for fast web view, the first page and what it uses first, with hint tables; an encrypted document decrypted, the copy protected when `Protect` is given; no file I/O, never changes the source |
| `Pdflib.Page_Copies.Redactions` | `Write` (SPECIFICATION D55): emits a new document of every page of an open document with what lies under given areas removed, not covered: glyphs (the text around them kept in place), the pixels of images the page draws, images in forms, inline images, hidden objects, alternate text and annotations; each area painted black; a `Report` of what was removed; encrypted documents refused, repaired ones accepted (D58); no file I/O, never the source |
| `Pdflib.Annotation_Copies` | `Write` (SPECIFICATION D41): emits a copy of an open document with one appended incremental update adding `Highlight` (quads, appearance) and `Note` markups, (D44) `Ink` (optionally a highlighter `Marker`), `Square`, `Circle`, `Free_Text`, `Line` (optionally arrowed), `Polygon` and `Stamp` markups with appearances (a translated stamp names its standard stamp in `Stamp_Name`, D50), (D42) setting form field values and (D45) removing annotations already in the document or giving them new text, (D46) moving, resizing or recolouring them, (D57) signing the copy with a PKCS#12 bundle's key, (D72) starting it with the user's layer choices, through a caller's callback; encrypted documents get an encrypted update and repaired ones a complete cross-reference (D52), with a new page tree when repair rebuilt the page list (D53); no file I/O, never the source |
| `Pdflib.Text` | `Extract`, `Extract_Region` (Intersecting / Center_Inside): `Extracted_Text` with `Text`, `UTF_8`, `Cluster_Count`/`Cluster` (quad, baseline, advance, ink, code, font, glyph, mapping source, visibility, right-to-left, MCID), `Cluster_Of`, `Is_Inserted`, `Line`s, `Word`s, `Is_Complete`; `Extraction_Options.Optional_Content` usage settings (D34) |
| `Pdflib.Search` | `Find` (document page range or display list): `Search_Options` (case fold, Turkic folding, NFC, NFKC, white space, whole word, order, invisible text, bound), `Search_Result` with `Match_Count`, `Get`, `Matched_Text`, `Quad_Count`/`Quad`/`Cluster_Index`, `Truncated`/`Next`, `Is_Complete` |
| `Pdflib.Selection` | `Hit_Test` (cluster, distance, side, caret position), `Bounds`, `Range_Text`, `Range_Clusters`, `Range_Quads` |
| `Pdflib.Security` | `Info`: `Security_Info` (revision, string and stream ciphers, key bits, owner access, metadata encryption, `Permissions` of /P, reported and never enforced) |
| `Pdflib.Documents` | `Document`: `Open_File`, `Open_Memory` (shared context or private limits, `Password` for encrypted documents, `Repair` for damaged files, on by default), `Close`, `Set_Standard_Font_Directory`, `Set_CJK_Font` (`CJK_Collection`, `CJK_Style`), version, revisions, `Was_Repaired`, open diagnostics, live bytes |

## Optional content (SPECIFICATION D34)

- A group's state is its default configuration's (/D BaseState, ON, OFF), adjusted by the usage application
  dictionaries of /D /AS for one event; visibility expressions (/VE) and the policies of /P combine group states.
  /Configs is never applied.
- The event, zoom, user and language are settings of each render (`Render_Options.Optional_Content`) and
  extraction (`Extraction_Options.Optional_Content`), not of the build: a display list keeps the content that
  these settings decide under a condition, so the same list can be rendered at every zoom and for every event.
  Content that no setting can change is decided once, at build.
- Defaults: the event of the list's build intent (View, or Print for a list built with `Intent => Print`); the
  zoom of the render's device matrix (DPI / 72 for `Render`; 1.0 in extraction); no user and no language (those
  categories then give no recommendation). `Apply_Usage => False` shows the default configuration's states.
- Search (`Pdflib.Search`) extracts with the default settings. A visitor of a list decides a command with
  `Display_Lists.Is_Shown`.

## Search and selection (phase 13)

- `Search.Find` searches a page range of a document (building and extracting each page in turn, never
  holding more than one operation at once) or one built display list. The comparison is literal unless
  options ask for case folding, NFC equivalence, white-space normalization or whole words; see the
  `Pdflib.Search` specification for the exact Unicode rules (17.0.0, not locale-dependent).
- Results are bounded by `Max_Matches` and the profile's `Search_Matches`. A bounded result is
  `Truncated`; `Next` is a cursor that continues exactly where it stopped. An empty query, one over
  `Max_Query_Length`, a page range outside the document and a cursor outside the range are
  `Invalid_Argument`. Unmapped text makes the result `Incomplete_Text` but its matches are returned.
- Every match has its original text and the canonical quads of every cluster it touches; text order and
  inclusion are those of `Text.Extract` (hidden optional content never, invisible text by default).
- `Selection` works on an `Extracted_Text`: `Hit_Test` gives the nearest cluster, its side and a caret
  position; `Range_Text`, `Range_Clusters` and `Range_Quads` give a contiguous range in text order,
  widened to whole ligature/ActualText groups. Rectangular selection is `Text.Extract_Region`.
- Development examples: `examples/bin/pdf_render FILE PAGE DPI OUT.ppm|OUT.rgba`, `pdf_info FILE`,
  `pdf_text FILE [QUERY]`. Only the examples write files, to the path their caller names.

## Text extraction (phase 9)

- `Text.Extract` works on a built display list (any build mode) and is an operation of its context:
  cancellable, bounded by `Extracted_Characters` (or the smaller `Max_Characters` option) and the work
  ceiling. Past a bound it fails with `Resource_Limit_Exceeded` and returns nothing, never a prefix.
- Rendering and extraction report separately: a page can render completely while its text is
  `Incomplete_Text` (a glyph nothing maps becomes U+FFFD, with `Unmapped_Text`), and a page whose glyphs
  cannot be drawn (a missing substitute) can extract completely.
- Every character is in exactly one cluster group (`Cluster_Of`) or was inserted by the spacing
  heuristics (`Is_Inserted`); a ligature or an ActualText span is one group, so selection takes it whole.
- `Reading_Order` (the default) is heuristic and flagged `Heuristic_Reading_Order`; `Source_Order` keeps
  the content stream's order. The heuristics are documented in the `Pdflib.Text` specification.
- Hidden optional content (for the options' usage settings, D34) and pattern/soft-mask text are never
  extracted; invisible text (render modes 3
  and 7, OCR layers) is, unless `Include_Invisible` is False. Results stay valid after `Close`.

## Fonts and text (phase 8)

- Text is drawn from the fonts a document embeds (TrueType, CFF, OpenType CFF, Type 1). A font it does not
  embed is drawn from a substitute only when the caller names a directory with
  `Documents.Set_Standard_Font_Directory`: pdflib then reads, under fixed file names, the 14 URW base35
  OpenType fonts that it distributes as separate files in `share/fonts/urw-base35` (AGPL-3 with a font
  exception; they are not part of the MIT library). Any directory holding those files works; the
  document never selects a path. Each substitution sets the `Font_Substituted` quality flag; the PDF's
  widths (or the standard 14 metrics) place the glyphs, never the substitute's.
- CID-keyed (CJK) fonts a document does not embed are drawn only with fonts the caller names, one file
  per collection and style: `Documents.Set_CJK_Font (Doc, Japan1, Sans, Path, Result, Face_Index)` for
  Japan1, GB1, CNS1 and Korea1, Sans and Serif. Any TrueType or OpenType file or face of a .ttc/.otc
  collection works (for example the Noto Sans/Serif CJK collections: faces 0 JP, 1 KR, 2 SC, 3 TC);
  pdflib ships none. `Set_CJK_Font` checks that the file exists and has the face; a file that cannot be
  read as a font is reported when first used, and its text is then treated as without a substitute.
  Glyphs come through the substitute's Unicode cmap (the CID's value in the Adobe-*-UCS2 map, else
  /ToUnicode) and are stretched to the PDF's widths; vertical text is drawn with upright glyphs (no
  vertical alternates). The selection rules are in `docs/PDF_SUBSET.md` and SPECIFICATION D31.
- Type3 glyphs are drawn by running their glyph procedures as content (`docs/PDF_SUBSET.md`); text
  that such a procedure shows is drawn but not extracted. The rendering mode has no effect on Type3 text
  except that modes 3 and 7 draw nothing; Type3 text never clips.
- Bitmap-only fonts draw each glyph as an image, a stencil in the text's colour or a colour PNG;
  shown in a clipping mode they are `Unsupported_Feature` (`Feature_Unsupported`).
- Glyphs that cannot be drawn (no program or substitute): a Strict build fails
  with `Unsupported_Feature` (`Font_Unsupported`, or `Glyph_Missing` for a code without a glyph); a
  Best_Effort build leaves them out and returns `Incomplete_Rendering`. Their codes, widths and text are
  still read, so the text is placed and extracted, and invisible text with such a font builds completely.
  Text in a clipping render mode always needs its glyphs (the clip would be unknown).
- Glyphs appear in display lists as `Fill_Path`, `Stroke_Path` or `Fill_And_Stroke_Path` commands (one
  per shown string) after the string's `Text_Run`; clipping modes add a `Push_Clip` at `ET`.

## Concurrency, caching and cancellation (phase 14)

- Every public call is synchronous and may be made from any Ada task. A `Document` may be shared by
  tasks for queries, `Display_Lists.Build` and rendering; `Open_*` and `Close` need exclusive access
  (join the users first). Opening a document starts no task. A display list is immutable once built and
  can be rendered by several tasks at once; it stays valid after `Close`.
- Each call is one operation of its context. At most `Max_Concurrent_Operations` run at once per
  context; a call beyond that fails at once with `Resource_Limit_Exceeded` and `Limit_Exceeded`
  (it never waits). Memory of all documents, caches and retained display lists of a context counts
  against `Total_Live_Bytes`.
- Decoded image XObjects are shared through a per-document cache bounded by `Cache_Bytes`, keyed by
  the image stream and the colour-space resources it was decoded with. Entries used by a live display
  list are pinned and never evicted; others are evicted least recently used first. If nothing can be
  evicted, the image stays private to its list. Two builds that decode the same image at the same time
  both pay for it; the first to finish publishes it. Only complete, validated decodes are published:
  a failed or cancelled decode leaves the cache untouched. Accounting is conservative: each list is
  charged the full size of the images it holds, and so is the cache.
- Locks (protected objects) cover only counters, maps and handles; no decoding, rendering, I/O or
  visitor callback runs under a lock, so a `Visitor` may call back into the library.
- Cancellation is cooperative. A `Cancellation.Token` passed to `Open_*`, `Build`, the render calls
  and the navigation, annotation and form queries is polled when the operation starts and then every
  `Cancellation_Interval` work units: in parsing, filters (including Flate and DCT adapter loops), image
  decoding and resampling, path flattening, scanline rendering, transparency compositing, name, number,
  outline and field tree traversal. A cancelled call returns `Cancelled` with `Operation_Cancelled`
  and leaves no partial result: no display list, no surface, no cache entry. Latency is bounded by
  the work between polls plus the longest indivisible upstream call: one zlib `Translate` of a 16 KiB
  input chunk, or in a DCT decode 4,096 bytes of entropy-coded input or one MCU or pixel row of
  reconstruction (jpeglib polls the operation through `Decoding.Options.Continue`). Text building,
  glyph rasterization and extraction poll like any other work.
