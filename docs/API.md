# Public API

Generated reference: `alr exec -- gnatdoc -P docs/public_docs.gpr` (phase 16). Implemented public packages:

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
| `Pdflib.Display_Commands` | typed display commands: paths, clips, forms, images, shadings, transparency groups, text runs, marked content; colours, stroke styles, blend modes, soft-mask and pattern references |
| `Pdflib.Display_Lists` | `Build` (Strict / Best_Effort, intent View / Print, annotations on or off), `Is_Complete`, `Length`, `Element`, `Segments`, `Dash_Lengths`, `Text_Bytes`, `Name`, `Image_Count`, `Image` (size, stencil, alpha, interpolation), `Visit`, `Clear`; snapshots survive `Close` |
| `Pdflib.Rendering` | `Render` (DPI), `Render_Tile` (device matrix + pixel rectangle), `Render_Into` (caller buffer and stride), `Thumbnail`, `Page_Transform`, `Page_Region`; `Surface` with `Pixel`, `Bytes`; formats RGBA8_Premultiplied/RGB8; antialiasing grids |
| `Pdflib.Navigation` | (all queries take an optional cancellation token) `Find_Destination`, `Get_Outline`, `Get_Page_Label`, `Get_Links` (canonical rects and quads), `Get_Features` (active content and attachments, never run); inert `Destination` and `Link_Target` values |
| `Pdflib.Annotations` | `Get_Annotations`: subtype, canonical rectangle, flags, text, appearance state, actions |
| `Pdflib.Forms` | `Get_Fields`: AcroForm hierarchy, inherited type/flags/values (passwords withheld), widget counts, signature presence; `Form_Info` |
| `Pdflib.Documents` | `Document`: `Open_File`, `Open_Memory` (shared context or private limits), `Close`, `Set_Standard_Font_Directory`, version, revisions, open diagnostics, live bytes |

## Fonts and text (phase 8)

- Text is drawn from the fonts a document embeds (TrueType, CFF, OpenType CFF). A font it does not
  embed is drawn from a substitute only when the caller names a directory with
  `Documents.Set_Standard_Font_Directory`: pdflib then reads, under fixed file names, the 14 URW base35
  OpenType fonts that it distributes as separate files in `share/fonts/urw-base35` (AGPL-3 with a font
  exception; they are not part of the MIT library). Any directory holding those files works; the
  document never selects a path. Each substitution sets the `Font_Substituted` quality flag; the PDF's
  widths (or the standard 14 metrics) place the glyphs, never the substitute's.
- Without a usable font, a Strict build fails with `Unsupported_Feature` (`Font_Unsupported`, or
  `Glyph_Missing` for a code without a glyph); a Best_Effort build leaves the text out and returns
  `Incomplete_Rendering`. Text in a clipping render mode always needs its font (the clip would be unknown).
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
  input chunk, or one whole DCT image decode in jpeglib (bounded by `Image_Pixels`; jpeglib offers no
  cooperative cancellation, so this is not advertised as immediate).
