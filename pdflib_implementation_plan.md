# pdflib — Technical specification and phased implementation plan

**Status:** implementation baseline  
**Target:** first release, V1 (Alire crate version 0.1.0)  
**Project:** a read-only, native Ada 2022 PDF reader and renderer library  
**Audience:** implementation agents, reviewers and maintainers

## 1. Implementation mandate

Implement the complete library specified here, not a demonstration renderer or a wrapper around a foreign PDF implementation. Work through the phases in dependency order. A phase is complete only after its implementation, tests, documentation and mandatory verification pass. Preserve the supported subset and security policies throughout the work.

The primary use case is reading and displaying ordinary PDF documents from books, office applications, browsers, publishers and scanners. Consumers must be able to open a document, inspect pages and metadata, render any supported page at a requested resolution, extract and search Unicode text, and obtain geometry for selection, bookmarks, links and static annotations.

The library must work without a GUI, graphics driver, network connection or external PDF executable. Integrating a GUI is not a deliverable of this project. A CPU software renderer is mandatory.

### 1.1 Rules

- Ada 2022 exclusively for implementation, project-specific tools, test generators and fixtures written as code. No C, C++, Rust, Java, Python or shell-script implementation or helper programs. Alire, GNAT tooling and GNAT project files are permitted.
- No bindings to Poppler, PDFium, MuPDF, Ghostscript, FreeType, Cairo, libjpeg, system zlib or equivalent foreign document, font, rasterization or codec engines. No delegation through subprocesses.
- Correctness and security precede performance. Do not remove assertions, validity, range or overflow checks to improve benchmarks.
- Public APIs are documented with GNATdoc tags, public identifiers use conventional Ada naming, no reserved-word identifiers, and source lines are at most 120 characters.
- Alire GNAT 15.2.1, consistent with the existing textrender, guikit and project_tools projects. All compiler, builder, proof and documentation invocations are through Alire.
- Linux, Windows and macOS; no OS-specific assumptions in the parser, renderer or text engine.
- MIT license for pdflib code; third-party font assets, CMap data and fixtures have separately recorded compatible licenses and attribution. Do not relicense third-party assets.
- Tests use AUnit in a separate subcrate; 90% minimum line coverage; applicable SPARK units checked/proved with GNATprove; release verification mandatory.
- No scripting of any kind, including optional scripting. See §5. This policy is permanent and cannot be bypassed by an option or backend.
- Document processing is read-only. No network, external process launch, document-originated path resolution or filesystem writes.
- All code, test fixtures and documentation of new capabilities are delivered together; there are no placeholder implementations presented as supported.
- Keep one runtime library crate. Only add an external crate for an independently justified existing reusable project, not to split this project into arbitrary components.

### 1.2 Decisions and scope authority

This document makes the proposed baseline concrete: name pdflib, MIT code license, read-only PDF 1.7 profile with compatible PDF 2.0 reading, native software rendering, no encrypted files in V1, and no OCR. It does not claim complete ISO conformance, PDF/A validation, full fidelity for unsupported resources or complete accessibility compliance. The numerical limits in §8 are initial policy defaults selected for predictable desktop usage, not limits imposed by the PDF standard.

The operator, feature and test matrices below are normative for V1 of this project. If an implementation cannot meet an entry, report the discrepancy explicitly; do not silently reduce the advertised subset. Any scope expansion must preserve the permanent no-scripting and pure-Ada requirements.

## 2. Technical references

Use ISO 32000-1 (PDF 1.7) and the clarified common clauses of ISO 32000-2:2020 as the source of format semantics:

- PDF Association specification archive: https://pdfa.org/resource/pdf-specification-archive/
- ISO 32000-2:2020 and sponsored access: https://pdfa.org/resource/iso-32000-2/
- Approved corrections: https://pdf-issues.pdfa.org/32000-2-2020/
- Adobe PDF Reference 1.7 (historical, including operator and filter descriptions): https://opensource.adobe.com/dc-acrobat-sdk-docs/pdfstandards/pdfreference1.7old.pdf

Relevant ISO clauses: 7 syntax and file structure, 8 graphics, 9 text, 10 rendering, 11 transparency, 12 interactive features, 14 document interchange. Use the actual specification and applicable errata during implementation, not general summaries as a replacement. For TrueType and CFF details use the relevant OpenType/Adobe font-format specifications, and for UTF encodings the Unicode standard. Record edition and erratum decisions in docs/PDF_SUBSET.md.

## 3. V1 capability contract

### 3.1 Document features

| Capability | V1 contract |
|---|---|
| PDF versions | PDF 1.0–1.7; 2.0 only within this profile, with explicit version/extension warnings where necessary. |
| File structure | Header, EOF, startxref, classic xref tables, xref streams, hybrid xref, object streams, trailer chains, free entries and generations. |
| Incremental updates | Read newest effective revision; never write a new revision (amended by SPECIFICATION D41, D42 and D44: `Annotation_Copies.Write` emits a copy with one appended revision, adding annotations, drawings and form field values, to the caller, never to the source). Deleted/replaced entries cannot become active through an older table. |
| Linearization | Read a complete local random-access file; ignore optimization hints, not partial-download support. |
| Page tree | Catalog, ordered page traversal, inherited resources, MediaBox/CropBox/Rotate; other boxes exposed when valid. UserUnit honored. |
| Page content | Single stream and arrays in concatenated semantic order; graphics/text state preserved across array members. |
| Form XObjects | Nested bounded static content with local resources, Matrix, BBox, supported transparency-group semantics. |
| Images | Image XObjects, inline images, image masks, explicit masks, supported soft masks, native samples and filters in §10. |
| Graphics | Paths, clipping, strokes/fills, common colors, supported patterns/gradients and transparency in §12. |
| Fonts | TrueType, OpenType outlines, raw CFF, Type 0/CIDFontType0 and CIDFontType2 subset, standard base-font substitutes; see §13. |
| Text | Positioned glyphs, extraction, search, geometric selection, horizontal and vertical writing, documented reading-order heuristics. |
| Metadata | Info dictionary, document version, dates, title/author/etc.; XMP raw bounded bytes; no XML external entities or XML execution. |
| Navigation | Page labels, outlines, direct/named destinations, internal links. |
| External links | Return sanitized inert URI description only; never resolve or open. |
| Annotations | Supported static normal appearances, geometry, subtype and inert text metadata; see §15. |
| AcroForm | Read basic field hierarchy, names and stored values; paint existing static appearances only. No fill/edit/submit/calculation. |
| Optional content | Default OCG visibility and supported simple OCMD policies, with unsupported visibility expressions reported. No layer editing. |
| Encryption | Recognize effective trailer Encrypt and fail with Encrypted_Document before decoding affected objects. No password collection or decryption. |
| Attachments | Recognize presence; never open or launch. SPECIFICATION D43 lists attached files and decodes one for the caller on request. |
| Digital signatures | Recognize signature fields as inert metadata; no verification, trust judgment or signing. |
| Tagged PDF | Best-effort ActualText and marked-content information; no requirement for complete structure tree or logical accessibility order. |
| Output | Caller-owned pixel buffers, bounded owned image buffers, display lists, text/geometry and diagnostics. |
| Printing | Consumer uses pixel buffers or typed display-list API; no OS printing or PDF output. |

### 3.2 Permanently prohibited or deferred

Permanently prohibited: scripts, JavaScript, scripting engines, arbitrary PostScript execution, PDF Type 4 calculator functions, TrueType instruction execution, external file access or resources controlled by the document, auto-actions, process launch, RichMedia, multimedia (SPECIFICATION D54 lists and decodes their embedded data for the caller, never plays it), 3D execution, dynamic XFA, form submission, executable plugins. This does not prohibit fixed-format bounded drawing operations.

Deferred, not part of V1 (SPECIFICATION D41 and D42 later added copies with appended annotations and filled form fields, D55 redacted copies, D56 smaller copies and D57 signed copies): PDF authoring/editing, incremental save, password encryption/decryption, digital-signature validation, JPEG 2000, JBIG2, embedded legacy Type 1/PFB/PFA, Type 3 font glyphs, full ICC color management, spot-color separation output, PDF/A/X/UA conformance, full tags/tree extraction, OCR, document reflow, linearized streaming over HTTP, malformed-file cross-reference reconstruction, optional layer-state editing.

An unsupported feature used on a page must not be mistaken for an unused feature elsewhere. A file can open successfully while a selected page returns Unsupported_Feature or Incomplete_Rendering.

## 4. Existing dependency integration

Review actual current repository revisions before coding. The following observations came from the existing repository manifests, README files and textrender public font specification; do not assume future versions preserve the same API. Pin tested revisions/version constraints and record the lockfile/release policy.

| Existing project | Role and boundary | Required work |
|---|---|---|
| https://github.com/bracke/zlib | FlateDecode only; strict zlib-wrapped Deflate and bounded streaming decode. | Adapter for stream byte type, budgets, end/trailing bytes and error mapping. Verify strict Zlib_Header, not auto detection. Verify whole linked dependency closure is native Ada; isolate/disable foreign optional archive codec branches upstream if needed. |
| https://github.com/bracke/jpeglib | DCTDecode baseline/progressive 8-bit JPEG. | Verify in-memory API, dimensions/limits before allocation, components and Adobe color-transform handling. Extend upstream as needed to return PDF-compatible sample planes or color conversion controls; no duplicated JPEG decoder. |
| https://github.com/bracke/textrender | Existing TrueType and OpenType CFF/CFF2 font parsing, glyph-index lookup and Glyph_Outline callback. | Extend to load bounded memory without temporary files, raw embedded CFF where needed, CFF charset/CID mapping, explicit outline-completion status, and safe ownership/cleanup. Verify no TT hint execution. PDF-specific encodings, widths and positioning stay in pdflib. |
| https://github.com/bracke/i18n | Unicode case folding/normalization and word boundaries if currently provided. | Audit API and reuse Unicode data/algorithms without requiring locale-dependent PDF semantics. If missing, extend existing reusable Unicode support or provide a narrowly scoped internal implementation with pinned Unicode data. |
| https://github.com/bracke/messages | Localized diagnostic presentation in an optional adapter or consumer. | Keep machine-readable diagnostic IDs/arguments in core; catalog messages without mixing rendering and UI. |
| https://github.com/bracke/hostkit | Only OS-dependent source opening or portable tooling when standard Ada interfaces are inadequate. | Do not let document objects invoke it; no path expansion from fonts/links/streams. |
| https://github.com/bracke/project_tools | Tools, AUnit checks, release staging, hygiene, coverage and optional tool resolution. | Add tools subcrate checked through the normal project_tools mechanisms. Not a runtime dependency. |
| https://github.com/bracke/ada_quality | Standard quality measurement for this Ada project. | Ensure existing discovery/measurement tools see standard crate, tests and checks; run normal quality indicator policy. No runtime coupling. |
| https://github.com/bracke/cryptolib | Potential future decryption/signature support only. | Do not add a direct V1 dependency for encryption; audit any transitive dependency inherited from zlib. |
| https://github.com/bracke/guikit | Future consumer of RGBA output, display lists and text geometry. | No dependency on guikit in core; public API smoke demonstrates consumer independence. |

The currently inspected textrender Font.Load overloads accept paths, Glyph_Outline emits bounded outline segments yet may stop early without explicit failure, and it has direct index lookup. Do not conceal these API gaps. Add upstream completion-aware, non-path APIs with independent AUnit tests and preserve existing consumer APIs. Reuse shared glyph outlines, not a monospace font atlas.

The inspected zlib README describes unrelated archive modes and external codec paths; do not infer purity from the presence of a native Flate API. Validate the actual build graph, source/link dependencies, optional backend selection and link artifacts on each target platform. An upstream fix is a prerequisite if any forbidden foreign processing code is linked. Operating-system file primitives are not foreign PDF processing engines.

### 4.1 Upstream workflow

1. Inventory source, GPR, Alire manifests, public specs, tests and release checks in sibling checkouts. Record exact commit and tested compatibility in docs/DEPENDENCIES.md.
2. Prefer existing API or implement the smallest compatible general-purpose upstream extension. No PDF dependency in the upstream codec/font crate.
3. Add upstream acceptance tests, run its normal full checks and document new API. Do not vendor forks into pdflib or invent unstated interfaces.
4. Use root-level local Alire pins for sibling development (including transitive pins needed at root); release manifest resolves approved release versions without local paths.
5. The adapter exposes pdflib status and resource accounting; upstream types never become part of the stable public API. Build and verify with approved native implementations before enabling dependent features.
6. If an upstream prerequisite is blocked, stop the dependent acceptance work and report the exact missing capability; do not substitute a C library, temp-font file or unbounded parser.

## 5. No-scripting and trust boundary

A PDF content stream is a sequence of defined operands and painting operators. Interpret only the fixed operator set of §11 into typed render records. Do not build an arbitrary operand-language executor, script interpreter, plugin interface or document-controlled general application callback.

- Use a closed dispatch table/enumeration, validate arity/types, legal context, resource kind and every numeric domain. Unknown operators outside BX/EX are unsupported; inside compatibility sections unknown operators are discarded with their operands as specified, with no side effects.
- PDF Type 0 sampled, Type 2 exponential and Type 3 stitching functions are finite, bounded mathematical data evaluation only. Never process Type 4 code. Do not invoke external calculators.
- Decode TrueType outline contours/composites without executing fpgm, prep or glyph bytecode; CFF Type 2 charstrings are strictly bounded font geometry decoding, including bounded subroutine calls and permitted format-specific arithmetic. No arbitrary PostScript, external callbacks, random execution or unbounded recursion. Unsupported font operators fail explicitly; no generic stack-language API.
- Type 3 font character content streams are deferred even though they may be described through drawing operations.
- Never follow OpenAction, AA, JavaScript name trees, action chains, Launch, SubmitForm, ImportData, GoToR, GoToE, URI activation, rendition, sound/movie, reset, executable attachments or any action with side effects. Whitelist only internal GoTo destinations and inert literal URI link data in navigation APIs. No recursive action execution.
- Embedded file streams, external stream F/FFilter/FDecodeParms, external font references and remote URI resources cannot trigger document-originated I/O. External stream dependencies produce Unsupported_Feature, not a file read.
- Do not interpret XMP XML, XFA XML, SVG font tables or external data through a scripting/XML engine. Opaque metadata may be returned as capped bytes; consumer sanitizes display.
- File access is authorized by the caller when opening a source; supplied font fallback provider may map trusted asset IDs, never open document strings as paths. Document-originated content cannot select a process, executable, directory or network endpoint.
- Test no-scripting behavior structurally and dynamically. A file with ignored scripting and valid static content may render fully, with Active_Content_Ignored; a page depending on a prohibited calculator or unsupported representation fails or reports incomplete. No flag changes this policy.

## 6. Repository and build structure

Initial repository:

```text
pdflib/
  alire.toml
  pdflib.gpr
  AGENTS.md
  README.md
  LICENSE
  CHANGELOG.md
  src/                         -- public and private child packages
  tests/
    alire.toml
    pdflib_tests.gpr
    src/
    fixtures/                  -- original/minimal, license tracked corpus
  tools/
    alire.toml
    tools.gpr
    src/
      check_all.adb
      check_coverage.adb
      fuzz_pdf.adb
      generate_fixtures.adb
      check_subset.adb
  public_api_smoke/
    alire.toml
    pdflib_public_api_smoke.gpr
    src/
  examples/
    alire.toml
    examples.gpr
    src/
  share/fonts/                 -- redistributable fallback assets and notices
  share/cmaps/                 -- licensed predefined maps if bundled
  docs/
    SPECIFICATION.md
    ARCHITECTURE.md
    PDF_SUBSET.md
    DEPENDENCIES.md
    API.md
    API_CHEATSHEET.md
    AI_GUIDE.md
    QUICKSTART.md
    SECURITY.md
    ERRORS.md
    TESTING.md
    SPARK.md
    ROADMAP.md
    public_docs.gpr
```

Root crate is a library, not a binary. Examples and diagnostics tools are development executables. Use existing conventions from project_tools, jpeglib and textrender. Set GNAT version in every buildable subcrate. Root manifest test action must actually build and execute pdflib_tests and propagate its nonzero exit; do not silently succeed on build alone. Use direct Alire commands, not custom shell scripts. Tests, examples and tools pin root library locally and reuse sibling pins only as needed. Release checks reject unresolved local paths in the staged release manifest; do not publish anything automatically.

Prior to implementing packages, create AGENTS.md with the rules in §1, source layout, standard commands and phase acceptance instructions. Keep AI_GUIDE/ API_CHEATSHEET concise and up to date for local agents.

## 7. Architecture and API contract

### 7.1 Component ownership and dependency graph

```text
Caller
  -> Documents/Pages/Metadata/Outlines/Links/Annotations
       -> Source -> Lexer -> Object Parser -> Xref -> Object Resolver
       -> Catalog/Page Tree -> Resource Resolver
  -> Display_Lists / Rendering / Text / Search / Selection
       -> Content compiler -> resolved graphics and text operations
            -> Filters / Image Decode (zlib, jpeglib)
            -> Fonts / Encoding / CMaps (textrender)
            -> Geometry / Colour / Functions / Compositing
       -> immutable display list + glyph/cluster geometry
            -> software rasterizer -> pixel surface/tile
            -> text layout/index -> text/search/selection
```

No reverse dependencies from format-neutral geometry, rasterization or adapters into public document facades; no cyclic GPR dependencies. Use private child packages for internals. No public raw object mutation interface.

| Public package | Responsibility |
|---|---|
| Pdflib | Core status/result and common scalar/byte types; version and capability query. |
| Pdflib.Limits | Resource-limit profiles and validated caller overrides; no bypass flags. |
| Pdflib.Contexts | Limited controlled session owner for shared live-byte/work admission and cache policy, explicitly passed when sharing limits across documents. |
| Pdflib.Diagnostics | Stable code, severity, bounded diagnostic arguments, source/page/object locations. |
| Pdflib.Documents | Open from file or memory; controlled lifecycle, document version, page count and profile information. |
| Pdflib.Pages | Page lookup, boxes, rotation, UserUnit, page/pixel coordinate conversion. |
| Pdflib.Metadata | Info values and bounded raw XMP. |
| Pdflib.Outlines | Ordered hierarchical nodes and destinations. |
| Pdflib.Links | Page link regions and inert destinations/URI values. |
| Pdflib.Annotations | Static annotations and read-only form field data. |
| Pdflib.Geometry | Points, rectangles, quads and affine transforms. |
| Pdflib.Display_Lists | Build immutable page snapshot; typed read-only visitor for drawing commands/resources. |
| Pdflib.Rendering | Full-page and region/tile rendering; caller-owned and owned surfaces, thumbnail convenience. |
| Pdflib.Images | Pixel layouts, owned/caller-owned buffer validation (not an independent general image codec). |
| Pdflib.Text | Extract Unicode, clusters, words, lines and positions from a compiled page. |
| Pdflib.Search | Search page/document ranges; bounded matches, normalize/case options. |
| Pdflib.Selection | Hit-testing, range/quads and text extraction in canonical coordinates. |
| Pdflib.Cancellation | Protected cancellation token; task-safe request/query; no arbitrary document callbacks. |

Internal package families under Pdflib.Internal.*:
Sources, Checked_Arithmetic, Budgets, Lexer, Parser, Objects, Cross_References, Object_Streams, Resolver, Filters (per codec/predictor), Page_Trees, Resources, Content_Streams, Graphics_State, Fonts, Encodings, CMaps, Unicode, Colour, Functions, Patterns, Images, Paths, Rasterizer, Compositing, Text_Layout, Cache. Split large bodies into focused private children; design test seams via internal test units without exposing mutable implementation to consumers.

### 7.2 Public API essentials

The following operations and ownership semantics are required; final Ada signatures may refine types without weakening contracts. Document indexing, units, preconditions, error behavior, lifetime, task-safety, and boundedness in GNATdoc.

| API operation | Inputs | Output / ownership |
|---|---|---|
| Contexts.Create | Validated limit profile | Limited controlled shared context; optional private context per document if not supplied. |
| Documents.Open_File | Caller path (UTF-8), context or private limits, optional cancel token | Limited controlled document, status/diagnostics; library owns opened handle. |
| Documents.Open_Memory | Byte array, same controls | Owned copy by default; budget checked before allocating. No borrowed buffer in initial API. |
| Documents.Close | Document | Idempotent release; no partial-open handle leak. |
| Pages.Get | Open document, 1-based page index | Immutable page descriptor (boxes, rotation, scale), status. |
| Display_Lists.Build | Document/page index, view/print intent, limits, cancellation | Owned immutable, self-contained snapshot of validated required resources. No retained ephemeral source pointer. |
| Display_Lists.Visit | Snapshot, typed read-only visitor | Sequential drawing records; immutable resources valid during visitor; no callback under internal lock. |
| Rendering.Render | Snapshot, region/full page, DPI or explicit matrix, output format, background, cancellation | Bounded owned surface + result; fully rendered only if Complete. |
| Rendering.Render_Into | Same plus caller's buffer dimensions/stride | No write outside validated extent; transactional complete buffer or explicitly documented partial result. |
| Rendering.Render_Tile | Snapshot, full target device transform, integer tile rectangle | Pixel surface for requested intersected region, same sampling grid as full render. |
| Text.Extract | Snapshot, search/extraction options | Unicode text plus clusters/quads/mapping confidence, owned result. |
| Text.Extract_Region | Snapshot, canonical page rect, selection mode | Only intersecting requested clusters in documented order. |
| Search.Find | Document or snapshot, Unicode query, page range, options, max matches and cancel token | Bounded results, each with page and one or more original cluster quads; continuation or Truncated flag. |
| Selection.Hit_Test | Snapshot, canonical point | Nearest selectable cluster, optional affinity and distance. |
| Selection.Range | Snapshot, cluster cursors | Unicode text and canonical quads for range. |
| Outlines/Links/Annotations/Metadata queries | Document or page index | Bounded immutable value records; no action executor. |
| Capabilities | Library version/profile | Enumerated supported and prohibited features and default limits. |

Use limited controlled owner types for Document, Display_List, owned buffers and resources where non-copyable; use immutable/value descriptors for indices and geometry. No exposed raw access-to-variable pointers. Every returned collection has a documented max and enumeration/iteration alternative. Shared backing resources must have explicit refcount/controlled lifetime or copy ownership. A context is retained by its documents/snapshots/owned outputs through an immutable lifetime token plus protected accounting state; destroying the caller context handle closes admission of new documents but does not invalidate retained operations or accounting. Document-private contexts use the same accounting model. Define a context-wide concurrency cap and reject conflicting attempts to change shared limits after opening. A detached snapshot remains valid after Document.Close; it owns or safely retains immutable buffers and accounts their memory. Concurrent document queries are safe; caller must wait for in-flight document operations before closing or destroying it. Snapshot visitors and rendering may outlive the closed document. Define and test this lifetime behavior.

Open failure leaves the document closed. Do not partially mutate live handle on failed reopen (require closed before open). Invalid caller arguments return Invalid_Argument/Invalid_State, not unhandled exceptions; contract violations in internal programming may raise and must be investigated. File I/O is wrapped into IO_Error. No blanket exception handler converting programming errors into apparent successful parsing.

### 7.3 Types and coordinate conventions

- Binary: Interfaces.Unsigned_8 or Ada.Streams.Stream_Element, range-checked conversions at adapters. No binary data encoded as Unicode text.
- Offsets/lengths: unsigned 64-bit or a checked nonnegative 64-bit range type. Convert to Natural only after bounds checks including platform buffer capacity. Check addition, multiplication, shifts and signed conversions before evaluation/allocation.
- PDF names and strings retain raw bytes internally. Public user text is validated Unicode (Wide_Wide_String or a documented UTF-8 string type with validation/conversion); separate unresolved text from invalid UTF. Filenames are caller-supplied UTF-8.
- Page index is 1-based, object number positive, generation bounded by PDF format, glyph IDs font-specific and zero-based as appropriate.
- Canonical page coordinates: rotated/cropped display page, origin lower-left, x increasing right, y increasing up, units physical points (1/72 in) after UserUnit; keep matrix between original PDF user space and canonical space. Geometry returned by every navigation/text API uses this single convention.
- Device pixels: origin upper-left, x right/y down, pixel centers at integer + 0.5. DPI scale is dpi/72. Use box corners and rotation to calculate full dimensions by outward rounding; tile coordinates refer to same full-page grid.
- PDF matrix [a b c d e f] maps x to ax+cy+e and y to bx+dy+f. Define composition order explicitly with tests for translate/scale/rotation and nested forms. Compute common page transform exactly once. Use Long_Float or validated suitable equivalent for geometry; reject nonfinite/oversize intermediate values, never convert unvalidated coordinates to integer.
- RGBA8 premultiplied and RGB8 opaque outputs; documented byte order and row stride. Default opaque white rendering; transparent output permitted. Internal blending uses appropriate straight/premultiplied conversions and quantizes deterministically only at defined boundaries.
- Device-dependent and approximate-color results carry diagnostic/quality state, not a claim of exact color science.

## 8. Resource limits, diagnostics and failure policy

### 8.1 Initial default limits

All sizes below are binary units (KiB = 1024 bytes). Expose named fields, validate configuration once, and document their units and scope. Limits are independent ceilings, not reservations or a promise to allocate to each maximum. Charge actual buffers, caches, intermediate surfaces and decoder work before use. Phase 15 may tune defaults with measured evidence without weakening hard security invariants.

| Limit | Default | Scope |
|---|---:|---|
| Input_File_Bytes | 1 GiB | per document |
| Memory_Source_Bytes | 256 MiB | owned memory input |
| Document_Live_Bytes | 512 MiB | source copy + objects + data + caches + retained resources owned by document |
| Operation_Work_Bytes | 256 MiB | per live compilation/decode/render/search operation, including temporary allocations |
| Total_Live_Bytes | 768 MiB | per shared session/context across document, active operations, snapshots, and output owned by library |
| Max_Concurrent_Operations | 4 | per shared context |
| Object_Count | 500,000 | distinct indexed entries; sparse indexing, no dense allocation by object number |
| Max_Object_Number | 8,388,607 | format-profile cap |
| Revision_Count | 128 | Prev/xref traversal |
| Object_Nesting | 64 | literal nested arrays/dictionaries |
| Reference_Depth | 64 | active reference traversal |
| Page_Tree_Depth | 64 | active recursion |
| Page_Count | 50,000 | per document |
| Container_Entries | 100,000 | each array/dictionary |
| Token_Bytes | 1 MiB | single token/string decoded length capped separately |
| Numeric_Token_Bytes | 64 | single number token |
| Encoded_Stream_Bytes | 128 MiB | each stream; scan ranges bounded |
| Decoded_Stream_Bytes | 128 MiB | each filter output, all stages charged |
| Filter_Chain_Length | 8 | each stream |
| Total_Decoded_Bytes | 512 MiB | cumulative per operation; including discarded/filter intermediate work |
| Content_Operations | 1,000,000 | executed fixed graphics operations per page compilation, including nested resources |
| Content_Operands | 256 | top-level operands per operation; arrays separately bounded |
| Nested_Forms | 32 | active XObject traversal |
| Graphics_State_Depth | 128 | q/Q stack |
| Marked_Content_Depth | 64 | BMC/BDC |
| Pattern_Tiles | 100,000 | expanded tile visits per operation |
| Path_Segments | 1,000,000 | cumulative per page compilation/rasterization, including flattened segments |
| Curve_Subdivision_Depth | 24 | each curve |
| Font_Bytes | 32 MiB | decoded font stream |
| Font_Count | 1,024 | per document |
| Glyph_Operations | 50,000 | each glyph CFF decoding or equivalent outline work |
| Glyph_Outline_Points | 100,000 | each glyph; also cumulative page budget |
| Glyph_Subroutine_Depth | 10 | each CFF glyph |
| Glyphs_Per_Page | 1,000,000 | placements, not just unique IDs |
| CMap_Entries | 1,000,000 | expanded or compact interval representation budget |
| CMap_Use_Depth | 16 | active usecmap |
| Image_Width / Height | 32,768 pixels each | encoded and decoded |
| Image_Pixels | 32,000,000 | each image |
| Image_Decoded_Bytes | 128 MiB | each image |
| Output_Width / Height | 16,384 pixels each | full surface or tile |
| Output_Pixels | 32,000,000 | each output surface |
| Transparency_Group_Depth | 16 | active group stack |
| Function_Depth | 16 | active function recursion |
| Function_Samples | 4,000,000 | each sampled-function table; bounded interpolation work |
| Page_Coordinate_Magnitude | 10,000,000 points | input/output after transformations, with checked intermediary arithmetic |
| Outline_Depth | 64 | navigation tree |
| Navigation_Entries | 100,000 | labels/destinations/outlines/links/annotations per document cumulatively |
| Extracted_Characters | 2,000,000 | each extraction/search page |
| Search_Matches | 10,000 | per search batch with continuation |
| Diagnostic_Count | 1,024 | per operation; retain primary failure and suppressed count |
| Diagnostic_Bytes | 256 KiB | per operation |
| Cache_Bytes | 128 MiB | per document including compiled/temp-independent resource caching |

Also implement weighted work accounting for samples, scanline spans, curve edges, object visits, decoding iterations, text normalization and cross-reference processing. Default initial work ceiling 200 million charged work units per operation; define a reproducible work-unit charging table in SECURITY.md, validate before enabling each subsystem, and ensure the limit does not reset through nested calls/filters. High-level counts alone are insufficient to prevent quadratic work. Check cancellation regularly (at least once per 4096 units and at major allocations/stream blocks); allow an explicit caller-provided monotonic deadline for cooperative checks, not a hard real-time guarantee. Failing budgets produce Resource_Limit_Exceeded, never silent clipping, partial glyphs or success. No decompression-ratio-only rejection (valid highly compressible data exists); absolute and cumulative budgets control risk.

Budget objects share a task-safe aggregate allocation account with reservations released on finalization/failure. Reserve before allocating; account capacity and temporary copies, not just logical output length. Caller-owned pixel memory is not owned/accounted as live library bytes but its extent and work are always limited. Retained snapshots and caches keep reservations until freed. Bounded LRU eviction cannot evict pinned active resources; fail before exceeding cap. User may choose larger supported limits explicitly, subject to safe representability and cancellation checks. No unbounded/default-infinite limit.

### 8.2 Result model

Every operation returns a machine-readable status; optional bounded diagnostics record cause and locations. Use separate enums for document-opening state, operation status, and rendering/text completeness where needed:

- Success (fully supported semantics subject to declared approximation flags)
- Invalid_Argument, Invalid_State, IO_Error, Invalid_Document
- Unsupported_Version, Unsupported_Feature, Encrypted_Document
- Resource_Limit_Exceeded, Cancelled, Internal_Error
- Incomplete_Rendering / Incomplete_Text (only when caller intentionally requests best-effort or text mapping is ambiguous)
- Output_Too_Small, Truncated_Results

Diagnostics contain stable category/code, severity, optional byte offset/object reference/page index/operator/filter, bounded structured arguments, and suppression count. Never log document strings, passwords, full paths or URI content by default; do not execute or reparse diagnostic strings. Presentation through messages is a consumer/adapter concern. Include separate flags for Active_Content_Ignored, Font_Substituted, Unmapped_Text, Approximate_Colour, Unsupported_Visible_Content, Unavailable_Static_Appearance, and Heuristic_Reading_Order.

Default render is strict about visible content integrity: bad stream, unsupported visible resource, invalid operator/graphics state, unresolved font/image/mask or exceeded limits does not yield Complete. An explicitly requested best-effort mode may omit an independently isolated failed command/resource only when downstream graphics state remains known; abort unknown state paths and report all omissions and page status. Never call best-effort output accurate/complete. Ignored active actions with no visible effect do not make a static page incomplete. Unused unsupported resources do not block unrelated pages. Font substitutes, approximate CMYK or ICC Alternate and heuristic reading order identify quality independently of whether supported content was rendered; callers can reject approximations. Malformed structures are not corrected by guessing. Strict V1 reader does not reconstruct xrefs by unbounded scanning. Cancellation and resource-limit errors publish no unmarked partial output.

## 9. Binary parser and document resolution

### 9.1 Random-access source

Implement a limited source interface with Length, Read_At and Close, private file and owned memory implementations. Reads must validate offset/length and short reads without overflow. Use bounded chunk I/O, not load full file by default. File length and content are assumed stable while open; detect known length changes and short reads, document that external mutation of same-size content is not supported. Synchronize file seek/read pairs or use independent handles/cursors. No memory mappings required. Never permit the PDF to control a source path. Read header within bounded initial region (accept only documented whitespace/preamble compatibility if allowed); scan bounded tail for final valid startxref/EOF. Explicitly document and test tolerated trailing whitespace. Fail malformed offsets rather than searching arbitrary strings throughout the file.

### 9.2 Lexer and objects

Represent object kinds distinctly: null, Boolean, signed integer, real, name bytes, literal byte string, hex byte string, array, dictionary, indirect reference, stream (dictionary and validated source slice or decoded object-stream view). Distinguish missing key from explicit null. Numeric PDF grammar has no exponent or locale-specific comma; reject out-of-range values and nonfinite numbers. Exact integral offsets, lengths, generations are never parsed through floating point.

Support whitespace (PDF-defined bytes), delimiters, comments, #xx names, nested parentheses, escapes and octal escapes in strings, line continuations and line endings, hex odd-nibble padding, direct and indirect references, arrays/dictionaries and object boundaries. Enforce depth, token caps and entry counts before expansion. Duplicate dictionary keys are invalid by default (do not accept first/last unpredictably). Never treat binary stream bytes as code, object tokens or text.

Parse indirect objects only when expected object header/generation matches xref. For ordinary streams, honor validated /Length (direct or bounded indirect) and the EOL after stream; verify endstream/endobj and bounds. Do not locate endstream by unrestricted substring scanning. Resolve indirect lengths with active recursion guards; compressed object streams may not contain stream objects. Bootstrap xref-stream parsing without depending on the unresolved index (require safely resolvable metadata or fail). Handle spec-valid filter arrays and DecodeParms arrays after validation. External stream F references are rejected.

### 9.3 Cross-reference resolver

- Start from latest startxref; validate classic subsection ranges, offsets, generations and n/f entries; use sparse map, cap count and object number.
- For xref streams validate Type, Size, W, Index, byte counts, field widths and default type when width 0; reject overflow/unsupported types when needed. Decode with allowed xref filters and checked stream metadata. Handle type 0 free, type 1 position, type 2 object-stream number/index.
- Follow Prev with visited offsets and revision limit. Newest effective entry wins, including free/deleted entries. Apply hybrid XRefStm precedence per ISO rule (xref stream entries supplement/override same-revision table entries according to standard); merge revision once and do not treat a hybrid stream as a new independent document revision. Test conflict and cycles.
- Validate effective trailer and root; use revision inheritance only where specified. Unknown effective /Encrypt is not ignored (reject prior to ordinary encrypted object parsing).
- Resolve reference keys by number and generation; free/missing/mismatch fail as appropriate; distinguish legitimate graph sharing from active cycle. Type 2 references require generation 0 and matching object-stream entry. Xref entries for older revisions never override newest free entries.
- Object stream: validate /N /First, ordered or valid specified header pairs, offset bounds, object uniqueness and declared index. Parse exactly the claimed object slice; require consumed syntax and no unexpected stream/obj/endobj. Cache validated stream indices within budgets.
- Lazily resolve only needed objects. Detect cycles per active traversal, not globally for shared objects. Do not assume all objects are reachable. Publish immutable cache entries only after validation; corrupt entries must not poison unrelated cache data.
- Linearized files use regular effective xref structure and full-file reading. Validate supported dictionary if used; no network hints, partial reads or trust in declared linearization lengths.

### 9.4 Catalog and pages

Validate Catalog, Pages tree, node types, Kids, Parent compatibility, counts and cycles; build ordered page index without expanding malformed Count allocation. Derive actual count, report Count mismatch (error if structural inconsistency invalidates index). Resolve inherited Resources, MediaBox, CropBox, Rotate; validate rectangle coordinates and normalize per policy, choose crop intersection with media, defaults for Bleed/Trim/Art boxes where specified. UserUnit is a page entry (not arbitrary inherited state); validate positive, bounded and profile-valid value. Normalize Rotate to multiples of 90 modulo 360, reject nonintegral/invalid. Reuse shared resource dictionaries without mutation. Preserve Contents array order and continuous state; streams are logically concatenated with token separation per specification. Build navigation indexes lazily.

## 10. Stream filters and image decoding

### 10.1 General pipeline

Decode filters in declared order; validate filter names, matching DecodeParms shape and parameter domains, filter count, bytes in/out and end-of-data semantics. Charge intermediate buffers/work to operation. A filter must never accept trailing garbage where not permitted; require the correct stream terminator and validate the entire compressed payload. Normalize inline abbreviations only where legal (AHx/A85/LZW/Fl/RL/CCF/DCT etc.). Unknown filters are Unsupported_Feature. Encryption detection occurs before ordinary decoding, and Crypt filter is unsupported. Filter output is bytes or, at an explicitly typed terminal image codec stage, image samples; do not reinterpret image samples as compressed byte strings for another filter.

| Filter | Required behavior and tests |
|---|---|
| None | Exact bounded slice. |
| ASCIIHexDecode | PDF whitespace, > terminator, odd last nibble padded, invalid digit/error, bounded output. |
| ASCII85Decode | Valid groups, z only in legal position, last partial group constraints, ~> terminator, range/overflow validation. |
| RunLengthDecode | Literal runs, repeated runs, 128 EOD, short source and output limits. |
| FlateDecode | Strict zlib wrapper (not raw/gzip), checksum validation, bounded streaming, end/trailing bytes policy. Delegate to zlib adapter. |
| LZWDecode | Native 9–12 bit dictionary, clear/EOD, special next-entry case, EarlyChange 0 and 1, bounded output and dictionary, invalid code detection. |
| Predictor | TIFF predictor 2 at component sample depth, PNG predictor filters 0–4 with correct row bytes, bytes-per-pixel, parameter validation and per-row filter-byte rules; use for Flate/LZW only as applicable. |
| DCTDecode | Native jpeglib, baseline/progressive 8-bit, grayscale/RGB/YCbCr/CMYK/YCCK conversion according to PDF DecodeParms/ColorTransform and codec metadata; reject unsupported image formats. |
| CCITTFaxDecode | 1D Group 3 (K=0), mixed Group 3 (K>0), 2D Group 4 (K<0); Columns, Rows, EndOfLine, EncodedByteAlign, EndOfBlock, BlackIs1, DamagedRowsBeforeError (strict reader rejects any damaged row, reports the reason, and does not synthesize missing pixels). |
| JPXDecode/JBIG2Decode/Crypt | Explicit unsupported; no alternate executable decoder. |

Predictor domains: support Colors, BitsPerComponent (1, 2, 4, 8, 16 as applicable), Columns; compute ceil samples*bits/8 using checked arithmetic; validate full rows and pad bits as appropriate. For PNG predictors 10–15, use the specified row selector semantics, including adaptive predictor. For TIFF horizontal differencing, unpack/accumulate at sample depth, not blindly byte-add packed sub-byte channels. Adapt predictor test vectors from specification and original hand-calculated cases. CCITT must bound bit consumption, run lengths, row transitions, reference line storage and malformed/EOL recovery; never return stale/uninitialized scanlines.

### 10.2 Image resources

Resolve Image XObject Width, Height, BitsPerComponent, ColorSpace, Decode, Interpolate, ImageMask, Mask and SMask. Reject contradictory subtype/metadata or unsupported BPC. Support 1, 2, 4, 8, 16-bit samples as legal for relevant image types; sample rows byte-aligned per PDF. Validate declared dimensions against decoder dimensions/component count before compositing. Apply Decode arrays to samples (including reversed image masks, indexed lookup and CMYK) before color conversion per specification. Use explicit color-key mask ranges in original sample space; handle explicit stencil masks and grayscale image soft masks including supported Matte handling; do not apply wrong alpha or confuse a stencil with ordinary black/white image. Reject unsupported mask combinations.

Inline images BI/ID/EI must use context-aware tokenization and bounded termination: parse dictionary with legal abbreviation expansion, determine unfiltered byte extent when possible, use decoder-consumed end markers/bounded validated candidates otherwise. Validate EI as operator boundary and subsequent syntax; ambiguous/malformed inline image termination gives an error rather than interpreting image bytes as page operators. Test embedded EI-like byte sequences. The image is painted through current CTM/clip, with nearest/bilinear sampling according to Interpolate (documented policy), consistent full-page/tile pixel centers. Report any mismatch in sample counts and dimensions; do not crop silently.

## 11. Content processing and precise operator profile

Each stream compiles to immutable typed commands, not a retained source-language program. Resource resolution is local to page/form/pattern. Use strongly typed operand decoding, a bounded vector per operator, and explicit context stack. Preserve painting order. Separate compiler state from renderer state; validated commands include transforms, clip resources, colors, alpha, masks and glyph geometry. Shared resources immutable and retained by snapshot. A command visitor observes typed paths, glyphs, images, groups and clip operations in paint order, without resolving raw PDF instructions. Retain the source location for errors.

### 11.1 Operator coverage

All operators in the following groups are required with validated operand arity and contexts. Literal operator spelling is case-sensitive.

| Operators | Arity/types and behavior |
|---|---|
| q / Q | 0; save/restore graphics state; bounded stack; underflow invalid. Current path is not a graphics-state stack member. |
| cm | 6 numbers; concatenate CTM in spec order; reject invalid arithmetic, deal with singular transforms according to paint geometry without unsafe inversion. |
| w J j M | 1 each; stroke width, cap, join, miter limit; exact integral caps/joins and valid domains. Zero width hairline handled at device scale. |
| d | array of nonnegative lengths + phase; normalize legal patterns, reject zero-sum except empty solid array. |
| ri / i | 1 name / 1 number; valid rendering intent and flatness, document approximation if device/output model cannot implement intent. |
| gs | 1 name; resolve ExtGState keys from allowlist (§12.4), never invoke arbitrary functions or actions. |
| m l | 2 numbers; move/line with current point rules. |
| c | 6 numbers; cubic curve. |
| v y | 4 numbers; shorthand cubic controls using current/end point semantics. |
| h | 0; close subpath. |
| re | 4 numbers; rectangle including orientation from signed dimensions. |
| S s | 0; stroke / close-and-stroke. |
| f F f* | 0; nonzero / obsolete synonym / even-odd fill. |
| B B* b b* | 0; fill then stroke, with rule and close variants. |
| n | 0; end path without paint; apply pending clip. |
| W W* | 0; pending nonzero/even-odd clip; apply on following path-ending operator in specified order. |
| BT ET | 0; begin/end text object; initialize text matrices, enforce valid nesting. |
| Tc Tw Tz TL Tf Tr Ts | 1 number each except Tf name+size; character/word spacing, horizontal scale, leading, font and size, rendering mode 0–7, rise. Preserve PDF units/sign. |
| Td TD | 2 numbers; move text line matrix; TD sets leading as specified. |
| Tm | 6 numbers; set text and line matrices. |
| T* | 0; move to next text line. |
| Tj | 1 byte string; decode and place glyphs. |
| TJ | 1 array of strings and numeric adjustments; consume adjustments in correct writing direction and units. |
| ' | 1 byte string; next line then show. |
| " | 2 numbers and byte string; set word/character spacing then next line and show. |
| CS cs | 1 name; select stroke/nonstroke color space. |
| SC sc SCN scn | components as defined by active color spaces, optional pattern name only in legal Pattern space; validate count and kind. |
| G g | grayscale argument; set DeviceGray and color. |
| RG rg | 3 numbers; DeviceRGB. |
| K k | 4 numbers; DeviceCMYK. |
| sh | 1 name; bounded supported shading (§12.3). |
| Do | 1 name; Image or Form XObject only; scoped state/resource stack, BBox and Matrix, cycle/recursion check. |
| BI ID EI | inline image syntax and specialized bounded read (§10.2), not ordinary 0-arity ops. |
| BMC BDC EMC | tag name; tag + property name/dictionary; 0. Track bounded marked content, ActualText and applicable optional content, not arbitrary property code. |
| MP DP | tag; tag + property; marked-content points, inert metadata. |
| BX EX | 0; bounded compatibility sections. Unknown operators and their operands ignored only within these sections where allowed. |
| d0 d1 | Type 3 glyph-only operators; unsupported for V1; invalid in ordinary page context. |

Do not ignore state changes that can affect later drawing. Unbalanced path/text/graphics/marked-content state is malformed according to context and spec, not silently repaired. Do not allow arbitrary stacking of operands across operators. Implement exact per-operator argument positions and restrictions in dispatch metadata tests. Use spec-defined initial graphics state (CTM, line settings, colors, alpha, text state, clip to page); Form restores caller state on exit, includes its matrix and BBox clip. Text modes 0 fill, 1 stroke, 2 fill+stroke, 3 invisible, 4–7 corresponding clip combinations including clip-only. Accumulate text clipping correctly and apply at text object end; invisible text can still be extracted.

### 11.2 Display-list and caching contract

- Typed commands: fill path, stroke path, draw glyph run/path, sample image, fill shading/pattern, push/pop clip, begin/end group, paint mask, plus precise state/canonical transforms necessary for equivalent replay. Internally optimize only after oracle tests.
- A path preserves subpath direction, original segment types, current point and closure. Transform/scaling semantics of path construction and stroking must handle changed CTM correctly per specification. Do not assume an arbitrary global transform for all paths.
- Store text source-order clusters and geometry separately from visible command list but linked by stable per-page cluster/glyph identifiers. Hidden/optional visibility and clipping retained; extraction options document inclusion of invisible searchable text and default exclusion of hidden optional-content.
- Form references can share immutable compiled resources only when key includes all inherited state relevant to the compilation; prefer correct explicit parameterization to unsafe caching. Include page/resource context, rendering intent, visibility profile, font asset identity, decoder version as applicable.
- Cached list only contains validated commands and immutable retained buffers, with versioned profile and completeness. Do not cache cancelled or malformed partial data as complete. Thread-safe LRU accounting, active pins and eviction; no lock held during decoding, rasterization, visitor or caller callback.

## 12. Geometry, color and rasterization

### 12.1 Software renderer

CPU-only Ada software implementation. Geometry and paint are separate from parser state. Choose a deterministic scan conversion algorithm with a documented sampling convention (e.g. fixed 4×4 subpixel grid, configurable to supported fixed levels). Start with correctness over optimization.

- Flatten quadratic/cubic segments adaptively after appropriate device-space transform at a defined device-pixel tolerance (initially 0.125 pixel). Use bounded iterative subdivision, reject budget exhaustion instead of prematurely flattening. Test extrema, degenerate curves, self-intersections and nonuniform transformations.
- Rasterize fills with nonzero winding and even-odd rules; consistent edge inclusion rule (half-open scan edges and pixel centers), correct implicit subpath closure. Preserve orientation. Clip to output rectangle before extensive scanline work; ensure thin and subpixel geometry not discarded.
- Stroke with width in appropriate user-space geometry, transformed to device space. Implement butt/round/projecting-square caps, miter/round/bevel joins, miter fallback, dash phase/wrapping and closed paths. Handle zero-length segments, zero-width hairlines, nonuniform transforms and degenerate cases per spec. Do not approximate all strokes as constant device-space line width. Construct stroke/fill coverage without double-painting overlapping stroke components.
- Keep clip masks/representations bounded, intersect successive clips (including text and nested resource BBox), restore clipping via graphics state. Use consistent subpixel combination or geometry intersection; naive double application of partial coverage is not correct. Recompute on demand for tile output with same sampling positions.
- Pixel blending must be deterministic and correctly handle transparency, paint order, coverage, opacity and masks. Avoid integer overflow; use tested conversion/rounding and alpha-zero handling.
- Whole-page and tiled rendering share device grid, background, interpolation footprint, clip and antialias rules. A tile has global pixel origin and correct paint order, not a separately transformed PDF page. Where a group/filter needs neighborhood/bounds, use bounded padding or render correct intermediate region; no seams.
- Allocate output via checked stride*height computation. Check caller's format, buffer bounds, stride and region before writing any pixels; protect padding/canary bytes. For strict failure, either render into bounded scratch and commit on success or return explicitly invalid contents as documented; prefer transactional scratch when feasible.
- Thumbnail uses ordinary rendering at fitted DPI/pixel dimensions, preserves aspect ratio, crop and rotation, no independent low-quality parser.

### 12.2 Color spaces

| Space | V1 contract |
|---|---|
| DeviceGray | Clamp valid color components per spec and convert to neutral RGB. |
| DeviceRGB | Direct output model with defined RGB encoding. |
| DeviceCMYK | Deterministic documented device-CMYK approximation; flag Approximate_Colour. Not print-proof color. |
| CalGray / CalRGB / Lab | Implement reference-white, black-point/range/gamma/matrix semantics and conversion via documented color math to output RGB. Validate parameter domains. |
| Indexed | Validate base space, hival (<=255), lookup length and index mapping; recursively resolve supported base space with budgets. |
| ICCBased | Use valid explicit Alternate, or standard default alternate for supported N where specified, signal Approximate_Colour and ICC_Profile_Not_Applied. Do not execute ICC profile functions or claim managed color. Reject unsupported alternate. |
| Separation / DeviceN | Deferred native spot-color representation; do not silently map. Optional future profile only if finite non-script tint transform is supported. V1 reports unsupported visible usage. |
| Pattern | Supported subset below. |
| DefaultGray/DefaultRGB/DefaultCMYK | Resolve resource override when legal to a supported space, cycle-check; do not ignore a visible override. |

Calibrated conversion should have standard formula tests; no generic color-management engine. Document rendering-intent limitations, overprint and black-point compensation. Never promise matching CMYK print output.

### 12.3 Mathematical functions, shadings and patterns

- FunctionType 0 sampled functions: bounded input/output dimensions (initial 1–2 input dimensions, 1–4 outputs), valid Domain/Range, Size, BitsPerSample, Encode/Decode; support linear interpolation (Order 1) and reject Order 3 for V1; compute sample addressing and work safely.
- FunctionType 2 exponential interpolation: valid C0/C1, N, Domain, Range and finite evaluation. Reject invalid domain/exponent combinations.
- FunctionType 3 stitching: bounded subfunctions, ordered Bounds, Encode, Domain and Range. Detect recursion, dimensions and boundary discontinuities; preserve specified boundary behavior.
- Type 4 always prohibited. No runtime policy override.
- Shading types 2 axial and 3 radial: Coordinates, Domain, Extend, BBox, Background where applicable, validated functions and supported color spaces; correct clipping and radial solution selection. Type 1 function-based and mesh types 4–7 deferred; explicit unsupported.
- PatternType 1 tiling with PaintType 1 colored and PaintType 2 uncolored, supported TilingType 1–3 semantics at defined resolution, Matrix, BBox, XStep/YStep and local resources. Bound cells intersecting target and clipping, prevent tile-limit reset; uncolored patterns use supplied base color and reject illegal color operations. PatternType 2 shading patterns use supported shadings and matrix/ExtGState. Unknown pattern/tiling features fail explicitly.
- Resource limits apply to all function calls, interpolation/sample steps, pattern repeats and nested content. Shared render commands never expand unbounded tile lists.

### 12.4 ExtGState, transparency and blending

Support these keys with their standard semantics: LW, LC, LJ, ML, D, RI, FL, Font, CA (stroking alpha), ca (nonstroking alpha), BM, SMask, AIS for supported masks, TK for supported text knockout semantics. Validate strict key/value type and legal range. Treat Type as structural. Implement default normal graphics state where entries absent.

- BM supports Normal, Multiply, Screen, Overlay, Darken, Lighten, ColorDodge, ColorBurn, HardLight, SoftLight, Difference, Exclusion; nonseparable Hue, Saturation, Color, Luminosity are deferred. For array BM choose the first supported mode as specified; reject required unsupported fallback when no usable mode. Test fully/partially transparent backdrops and alpha-zero.
- Source-over with correct blend formula in supported blending space, coverage and alpha handled separately. Render isolated and nonisolated groups with correct backdrop treatment; implement knockout behavior for the supported group paths, not a simplistic opacity multiply. Finite group bounds and scratch budget; nested groups retained only as needed. Group CS supported device RGB/gray (and documented approximate device CMYK where converted); unsupported group spaces fail.
- Implement /SMask None and soft-mask dictionaries (Alpha and Luminosity subtype of supported transparency Form XObjects, optional BC, transfer Identity or supported finite functions). Validate group and masks, correct alpha, bounding box, transform and restoration. Unsupported transfer Type 4 fails.
- Unsupported rendering features that may alter visible output (e.g. overprint OP/op/OPM when nondefault; nonidentity transfer TR/TR2 when unsafe/unsupported; BG/UCR/halftones) produce Unsupported_Feature or explicit incomplete result. Neutral defaults may be accepted; list exact handled defaults in subset matrix. Rendering-intent/flatness approximation must be identified where appropriate. Never treat an unknown state-changing key as harmless solely because current samples look plausible.
- Static annotation appearances replay in a scoped graphics state after ordinary page content, with view/print visibility checks and rectangle-to-appearance transformation.

Test each blend mode against independent expected numerical vectors, and each form/group/soft-mask composition against small hand-calculated colored pixel fixtures. A supported page can contain several modes and groups; combinations must work, not only isolated unit demos.

## 13. Fonts, encodings and glyph placement

### 13.1 Font coverage

Font handling is an integration project as much as parser work. PDF-specified encoded character codes are not necessarily Unicode, and Unicode extraction must never be used to replace encoded glyph selection.

| PDF font subtype | V1 implementation |
|---|---|
| Simple TrueType | Embedded FontFile2 / supported FontFile3 OpenType from bounded memory, appropriate cmap/encoding rules for symbolic vs nonsymbolic font, Widths/FirstChar/LastChar/MissingWidth. |
| Simple Type1 with standard base font name or supported embedded Type1C CFF | Use licensed fallback outline assets for standard 14 where absent; embedded compact font format through textrender raw CFF extension. No PFA/PFB interpreter or embedded Type1 FontFile. |
| Type0 | Composite font with bounded Encoding CMap, one supported descendant, code-to-CID and writing-mode resolution. |
| CIDFontType2 | Embedded TrueType/OpenType; CIDToGIDMap Identity or validated stream as applicable, DW/W and DW2/W2. |
| CIDFontType0 | CFF CID-keyed outlines and CID-to-glyph via CFF charset/mapping, DW/W and DW2/W2. |
| Type3 | Deferred; visible use reports unsupported. |
| Nonembedded arbitrary fonts | Explicit configured caller-owned trusted substitution provider or deterministic bundled fallback when mapping can be established; emit Font_Substituted/Missing_Glyph; no OS font discovery required. |

Need decide font assets before implementation phase 8: use redistributable metric-compatible substitutes for Helvetica, Times, Courier (regular/bold/italic/oblique combinations), Symbol and ZapfDingbats wherever possible, with recorded sources, licenses, checksums and glyph mapping verification. Do not bundle proprietary Adobe fonts. Resolve aliases and six-letter subset prefix only according to relevant PDF rules; font lookup uses validated logical names, never document-selected file paths. For an unavailable glyph in strict mode with no valid substitute, report incomplete or unsupported, do not draw invisible fake success. No font subset writer or general-purpose shaping engine required.

### 13.2 Character maps and decoding

- Preserve raw character bytes. Simple fonts map one-byte codes via PDF Encoding, StandardEncoding, WinAnsiEncoding, MacRomanEncoding, MacExpertEncoding and Differences (as applicable), glyph names and font cmap rules. Provide Adobe glyph-name mapping data with verified license (including uniXXXX/uXXXXX conventions as applicable). Implement Standard 14 metrics/encodings independently of substitution font nominal metrics.
- Composite fonts parse CMap subset: codespacerange, cidchar, cidrange, bfchar, bfrange, WMode, bounded usecmap/predefined maps and relevant metadata. Reject overlapping/ambiguous code ranges unless spec-defined precedence; validate counts, range increments, byte lengths (1–4 for code spaces) and valid destination encodings. CMap files use restricted grammar/data operators, not a PostScript interpreter; syntactic wrappers required for recognized resource declarations are parsed as inert structure, never evaluated.
- Identity-H/Identity-V required. Include verified licensed static predefined Adobe-GB1, CNS1, Japan1 and Korea1 CMaps. Required names are horizontal/vertical H/V pairs for UniGB-UCS2, UniGB-UTF16, UniCNS-UCS2, UniCNS-UTF16, UniJIS-UCS2, UniJIS-UTF16, UniKS-UCS2, UniKS-UTF16, GB-EUC, B5pc, 90ms-RKSJ and KSC-EUC, plus all their required usecmap bases. Enumerate actual collection/supplement versions and additional included map names in docs/PDF_SUBSET.md and fixture manifest; unknown predefined map yields unsupported rendering if glyph mapping depends on it. Predefined map asset generation is deterministic Ada tooling or pinned licensed data import, not a runtime downloader.
- ToUnicode: use valid map when present for extraction; handle multi-codepoint strings such as ligatures, surrogate pairs, bfrange sequential destinations and array destinations. Never use ToUnicode to select CID glyphs instead of the encoding/CID map.
- Extraction fallback: standard encoding/glyph names, trustworthy character map inversion/collection Unicode mapping only when unique and validated; otherwise replacement U+FFFD plus Unmapped_Text and incomplete text metadata. Preserve raw cluster identity; never invent replacement textual words. Invalid UTF-16 surrogate sequences become documented invalid mapping diagnostics.
- Render horizontal and vertical text by font metrics and PDF widths (W/DW, W2/DW2 vertical origin/advance, explicit simple Widths), not substitute font widths. Validate lengths and ranges; compact interval representation for large ranges.
- Parse font descriptor, flags, bounding box, ascent/descent, MissingWidth, embedded bytes. No external font file references, no font-supplied SVG rendering, no hint bytecode. Embedded fonts have separate byte/point/subroutine/glyph operation accounting; incomplete upstream glyph callback results mapped to explicit failure.

### 13.3 Text state and layout

For every text-show operation calculate glyph location from text matrix, current CTM, font size, horizontal scaling, rise, character/word spacing, writing mode and TJ offsets as defined in the standard. Word spacing applies according to single-byte code 32 rules, not extraction-space inference. Tm, Tlm and leading updates in exact operator order. Keep font units and actual page advance separate; use glyph outline transforms from textrender with appropriate font matrix/units. Handle negative scaling/reflection, rotation and vertical text. Process PDF glyph sequences as supplied; do not reshape through typical GUI string shaping.

Each cluster record retains page index, logical/source order, raw code bytes (bounded internal or optionally exposed), font ID, glyph ID(s), Unicode mapping (one glyph may map to multiple scalars), advance vector, baseline, oriented quadrilateral and ink bounds, visibility, mapping confidence and marked-content linkage. Extract spaces from real mapped spaces or documented geometric gap heuristics; do not infer glyph geometry from Unicode string length. Text rendering mode/clip does not destroy extraction from invisible OCR layer by default. Handle ActualText as bounded replacement across the marked-content span; attach cluster geometry union; do not repeat replacement per glyph. If extraction impossible, render valid outlines and report incomplete text separately.

## 14. Unicode extraction, search and selection

Public results use validated Unicode and stable cluster-to-text mapping. Offer source order and heuristic reading order; never claim exact semantics for untagged PDF. For reading order group by orientation, baseline and line/word gaps; preserve paint/source order within reliable runs, consider columns, right-to-left and vertical writing. Use documented conservative strategy for mixed-direction scripts and uncertain order; flag Heuristic_Reading_Order. Reuse existing Unicode bidi/word-boundary functionality if available and suitable, not locale-dependent PDF lexical parsing. Allow exact source order and preserve original scalars. No OCR generation.

Search:
- Case-sensitive literal default; optional Unicode case folding, NFC (explicit opt-in), whitespace normalization and optional whole-word matching. Pin Unicode version; handle multi-scalar folds without losing original cluster indexes.
- Normalize with an origin-index map from every normalized scalar to one or more original cluster indices; match ranges produce all corresponding quads, no invalid byte indexing.
- Search within supported page ranges; matches can span line breaks when whitespace-normalization option permits, not cross page boundaries by default. Empty query invalid; bounded query length and result count; support cancellation, truncation and documented continuation cursor. No arbitrary regex/script support in V1.
- Use bounded linear or demonstrably controlled search algorithm rather than repeated concatenation/naive quadratic matching over long documents.
- Hit-test canonical quads using oriented geometry, with distance and tie-break by defined text order. Selection supports char-cluster cursors, rectangular intersection and contiguous ranges, returning source text and quads. Ligature/ActualText selection may select whole mapped cluster; document this granularity.
- Unicode text and bounding boxes retain their mapping even for rotated/cropped pages, RTL, ligatures, extraction fallback and hidden OCR text. Test same page through GUI-independent API smoke.

## 15. Metadata, navigation and static document features

- Parse Info strings with PDFDocEncoding and Unicode BOM rules; supported PDF 2.0 UTF-8 BOM text strings where applicable. Treat PDF dates as parsed fields with optional components/timezone and original raw value; do not invent timezone for absent components. Bounded XMP stream bytes, not XML interpretation. Metadata can contain untrusted text; diagnostics and examples escape display appropriately.
- Page labels: bounded number-tree traversal, prefixes and supported decimal/Roman/alphabetic numbering; use page index fallback for absent label, wrong type reported.
- Outlines: First/Last/Next/Prev/Parent tree links, title, child hierarchy, open/closed state per Count sign where valid, direct or named destination resolution; ignore forbidden actions, protect cycles and entries. Named destinations from legacy Dests dictionary and Names/Dests tree, validate ordered keys/Limits and duplicate policy. Avoid unbounded traversal of irrelevant name trees.
- Destination modes XYZ, Fit, FitH, FitV, FitR, FitB, FitBH, FitBV with typed optional coordinates/zoom, validate document page reference and transform to canonical units; preserve mode rather than executing navigation. Malformed target gives diagnostic independent of page rendering. Do not trigger actions.
- Links: Link annotations with Rect, valid QuadPoints and typed local Dest/GoTo or inert URI bytes/text; no scheme execution, URL normalization/network lookup; flag unavailable/forbidden actions. Expose sanitized display form separately if needed; retain only bounded inert data. No document-controlled interaction or click callbacks in core.
- Annotations: Rect, subtype and safe static metadata (Contents, flags) for common Link, Text, Highlight, Underline, StrikeOut, Squiggly, Stamp, FreeText, Square/Circle, Ink and Widget. Render existing AP/N stream or selected appearance state via AS and AP/N dictionary, matrix/BBox mapping to Rect, correct page rotation, visibility/print flags, and supported graphics. No dynamic appearance synthesis except explicit simple fallback defined and tested later (not required in V1). An invisible/nonprinting flag is respected for chosen render intent. Missing required visible appearance flagged Unavailable_Static_Appearance/Incomplete_Rendering; absence for inherently nonpainting links is not an error. Unsupported appearance affects only selected visible annotation.
- Basic AcroForm: bounded field tree, parent/kids links, fully qualified names, FT/Ff/T/V/DV, read existing text/choice/button values as inert data; no password disclosure from hidden values (sensitive field handling documented), no submit, calculations, dynamic XFA or generated widgets. Render existing Widget appearances only. If NeedAppearances and missing appearance, report explicit incompleteness rather than generate a misleading field. Signatures merely recognized; never report verified.
- Optional-content: use catalog OCProperties default config with BaseState, ON/OFF precedence and supported view/print state settings; support OCG and OCMD AnyOn/AllOn/AnyOff/AllOff policies on marked content/XObjects/annotations. Unknown VE or unsupported usage/config semantics affecting visibility must fail/report incomplete instead of showing hidden content as default. Handle state scope while still processing nonpainting state semantics per standard. No UI layer editing or automatic behavior.
- Attachments and unsupported multimedia/3D objects remain inert. Presence diagnostic is sufficient; do not decode/copy payloads or follow file specifications. SPECIFICATION D43 and D54 decode attached files and embedded sound and video for the caller on request; nothing is opened, played or followed.

## 16. Tasking, caching and lifecycle

Implement independent operations first, then concurrency after serial correctness. Expose synchronous calls naturally callable from Ada tasks. Provide bounded optional render-batch facility only if useful to consumers; no background tasks started merely by opening a PDF. Use protected objects for cache maps, reservation accounting, cancellation and job coordination. Locks protect brief structural changes, never I/O, lengthy decode, renderer work or callbacks. Define lock order and prohibit recursive lock ownership; avoid shared mutable parser/graphics state. Each operation owns its cursor and render context.

Separate immutable page/display resources from per-operation scratch; publish validated immutable data atomically, no partially initialized cache entry. If two tasks independently decode same resource, budget both or coordinate through an explicit in-flight record that wakes waiters on success/failure/cancel without deadlock. LRU respects active pins; eviction cannot invalidate existing handles. Aggregate budgets persist across outstanding tasks and retained snapshots. Cancellation checked in parser loops, filters, font decoding, path tessellation, image resampling, scanline rendering, navigation traversal and search. Extend upstream calls for cooperative cancellation/bounded chunks if existing API cannot bound latency; do not advertise immediate cancellation for indivisible calls. Tests must exercise parallel pages, repeated same-page builds, cache eviction under pressure, cancel while waiting/decoding, stale data and shutdown. Hash full output against serial reference for deterministic same-configuration render.

## 17. Verification strategy and quality gates

### 17.1 Test layers

1. AUnit pure-unit vectors: checked arithmetic, tokenization, dictionary semantics, stream filters, predictors, matrix math, fill/stroke geometry, colors, alpha, function evaluation, font code/CID maps, text positioning and normalization.
2. Structural fixtures: minimal original hand-authored PDFs and deterministic Ada generator for precise offsets, object/xref streams, filter chains and revisions. Fixture writer is a test-only program, not production PDF creation API.
3. Rendering fixtures: tiny pixel-oracle pages with mathematically known geometry/solid colors/alpha, anti-aliased edges, all modes, transforms, nested forms, clips, images, text and rotations; check exact invariants and numeric tolerances separately. Reference image byte assets are frozen, licensed and documented, not generated by the renderer under test in the same run.
4. Integration corpus: licensed or self-created ordinary PDFs from office/browser/technical and scanned use; representative fonts/CMaps, Unicode/RTL, transparency, compressed/hybrid xrefs, optional content, annotation and image features. Record source/provenance, SHA-256 if available, expected capability profile/page status, expected text snippets and reviewed render baselines. Do not distribute copyrighted documents without permission.
5. Malicious/malformed fixture families: truncate at every position of small fixtures, wrong offsets/lengths/types, arithmetic overflow, deeply nested objects, cyclic refs/page trees/forms/functions/CMaps, repeated pattern tiles, long LZW/CCITT runs, compressed bombs, JPEG dimension mismatch, malformed font tables, invalid sampled functions, ambiguous inline images, scripts/actions and external F streams. Assert bounded status, cleanup, no forbidden side effects and no falsely complete rendering.
6. Property testing and deterministic fuzzing: Ada seeded byte/token/structure mutations, track reproducible seed/corpus, run debug/validation and release builds; check no hang, unchecked exception, unbounded allocations, out-of-bounds or leaked handles. Individual malformed documents may be rejected but the harness must continue. Release gate: at least 10,000 deterministic small inputs/mutations across parser/filters/content/font boundaries; longer dedicated campaign configurable, and every discovered regression persisted.
7. Public API smoke: separate external Alire consumer only public packages; open memory and path, rotate/crop a page, render/thumbnail/region/tile, extract/search/selection, inspect metadata/links and demonstrate detached snapshot after close. No GUI or external engine.
8. Concurrency/resource tests: budget aggregation, cancellation, simultaneous renders and searches, determinism, close after joined operations, cache pins and finalization. Use Ada protected instrumentation and bounded workloads, no timing-only flaky assertions.
9. Platform CI: GNAT 15.2.1 Linux, Windows, macOS; Unicode and long paths where supported, little/big endian-independent binary parsing, exact pixel baselines for deterministic supported configuration or documented numeric tolerance for floating-point-dependent edges. Never claim platform verified merely because build is portable.

Every V1 feature matrix row and supported operator has positive and negative tests with traceable IDs. Include combination/interaction tests. Release completeness checker (Ada) compares documented supported feature/status matrix and registered tests so that an advertised feature has linked tests. A test skipped due to missing font/corpus is not a pass of a mandatory release lane. Record optional external interoperability comparisons only if genuinely performed outside the required suite; production code and required tools never depend on other PDF engines.

### 17.2 SPARK and coverage

Focus first on checked arithmetic/ranges, bounded readers, primitive lexer helpers, predictor row math, sample indexing, transform validation and bitmap address calculations. Put applicable pure subunits into SPARK_Mode and document proof boundaries, contracts and assumptions in docs/SPARK.md; no fake or blanket disabling of checks. GNATprove legality where applicable and discharge run-time safety proof obligations for designated tractable units, including overflow/index/slice constraints. For non-SPARK orchestration and dependency boundaries, document why and test fault paths. A failed applicable proof is a release blocker unless an explicit documented review and policy permits a justified exemption; not an automatic downgrade.

Minimum 90% line coverage of production source (root code, actual executed AUnit/integration tests). Report denominator, exclusions with reasons (generated configuration or truly non-target code; do not exclude hard branches to game metric), per-package results and uncovered critical branches. Add focused guard/failure tests beyond overall coverage. Integrate with project_tools coverage helpers and ada_quality conventions. If dependencies are separately measured, report distinction; a high aggregate number cannot conceal untested parser/renderer security boundaries.

### 17.3 Standard verification commands and checker

Use root, tests, tools, examples and public_api_smoke Alire environments. AGENTS.md and README must give exact commands matching actual crate names. Initial command sequence (implemented tools/check_all orchestrates direct commands through project_tools; no shell-script dependency):

```text
alr exec -- gnatls --version
alr build --validation -- -f
alr test
alr exec -- gprbuild -P pdflib.gpr
alr exec -- gnatprove -P pdflib.gpr --mode=check --level=0
alr exec -- gnatprove -P pdflib.gpr --mode=prove --level=2
alr --chdir tests build --validation -- -f
alr --chdir tests run pdflib_tests
alr --chdir public_api_smoke build --validation -- -f
alr --chdir public_api_smoke run pdflib_public_api_smoke
alr --chdir examples build
alr --chdir tools build
alr exec -- gnatdoc -P docs/public_docs.gpr --style gnat --generate public --backend html --warnings -O docs/html
tools/bin/check_all
```

Adjust argument placement to the installed Alire version during phase 1 and record tested commands. Avoid check_all invoking itself recursively. The Ada check_all executable must validate toolchain version, crate structure, GNAT style/public comments, Ada-only source policy, dependency/link closure, unit/integration suites, public API smoke, coverage, subset/test inventory, GNATprove policy, docs generation, deterministic generator output, fixtures/assets licenses/checksums, platform-specific lanes and release manifest staging. Build examples and exercise meaningful smoke cases. Mandatory checks fail nonzero on missing tools, proof/test/coverage failure or unverified required lane; never print a release pass after skipping any requirement. Release staging validates manifests without local pins, rebuilds and tests with resolved native dependencies. Publishing/installing release remains a separate explicit decision.

## 18. Phased implementation plan

Each phase is an independently reviewable milestone. Start the task with the linked spec sections and named packages; inspect files and upstream APIs before editing. Add smaller spec-driven tasks when a phase is large, but do not change its exit gate. For each task record requirement ID, target files, prerequisites, implementation, acceptance commands, fixture IDs, measured results, remaining limitation and artifact/commit identity. Do not mark a parent task completed if children or mandatory acceptance tests are outstanding. Use the user's established model_runner spec workflow if available; keep task definitions concise and reference this file by section/requirement rather than copying all context. Do not create a new workflow framework.

### Phase 1 — Repository foundation, dependency audit and contracts

**Depends on:** none. **Spec:** §§1–8, 17.

Work:
- Create library/test/tool/examples/public_api_smoke crates and standard GPR structure. Pin GNAT 15.2.1, validate standard Alire commands; install no global alternate compiler.
- Write AGENTS, README, documentation skeleton, public GNATdoc API conventions, scope matrix, initial checks and AUnit test registration.
- Implement status/diagnostic/limit types, context ownership, cancellation, checked arithmetic and reservation accounting with real checks. Add default config tests.
- Audit zlib, jpeglib, textrender, i18n and project_tools current interfaces/build graph. Record exact revisions, upstream work tickets, license records; begin upstream improvements needed in later phases.
- Establish fixture generator/checker framework and public smoke using only actual implemented features; phase-introduced tests actually run.

Acceptance:
- P01-01 all crates compile in Alire validation profile with toolchain verified; no foreign PDF processing libraries or prohibited language files.
- P01-02 intentionally failing AUnit test propagates nonzero from alr test (demonstrate then remove failure).
- P01-03 limit validation and reservation tests cover overflow, over-budget, release on failure, concurrent reserve race.
- P01-04 public smoke imports root, diagnostics and limits without internal packages.
- P01-05 dependency/asset audit records blockers with owners and planned gates, no assumed unverified API.

Exit: check_all baseline green for implemented capability, documented pending lanes not misrepresented as V1 complete.

### Phase 2 — Random-access source, lexer and typed objects

**Depends on:** 1. **Spec:** §§7–9.2.

Work:
- Implement Sources, Checked_Arithmetic, Budgets, Lexer, Parser, Objects with raw bytes and offset-aware diagnostics.
- Define ownership/finalization, cursor read tests, validated numeric/name/string/dictionary and indirect-object parsing.
- Implement source-slice stream framing with known validated length; indirect length retrieval connects in phase 4.
- Implement cancellation/limits from the beginning. No eager entire-file load for file source.

Acceptance:
- P02-01 file and memory fixture lex identically including comments, # escapes, nested literal strings, odd hex, octal, continuation, end-of-line variants.
- P02-02 numbers have exact integer semantics; overflow, exponent, impossible offsets, malformed strings/dicts, duplicate keys, invalid references, truncated reads and token/depth limits deterministic.
- P02-03 stream length respects binary bytes that resemble endstream; wrong EOL/length/trailing markers rejected.
- P02-04 cleanup after open/decode failure; memory and file source resource accounting and unicode caller path test.
- P02-05 applicable read/index arithmetic units pass GNATprove gate, malformed vectors no Constraint_Error escaping.

### Phase 3 — Byte stream filters (foundational before xref streams)

**Depends on:** 2 and approved zlib adapter. **Spec:** §10.1 (non-image filters).

Work:
- Implement filter chain plus ASCIIHex, ASCII85, RunLength, Flate adapter, LZW and predictors. Validate parameters, output limits, consumption and terminators.
- Test native zlib-only dependency configuration; if unrelated C codec code is linked, fix upstream before enabling Flate acceptance.
- Add deterministic generated and fixed reference bytes tests, not only roundtrips through same decoder.

Acceptance:
- P03-01 each supported byte filter decodes independent reference vectors, rejects malformed/truncated data, strict wrapper wrong checksum/raw/gzip fails for Flate.
- P03-02 LZW clear/EOD, growth, EarlyChange modes, special code tests.
- P03-03 predictor rows at 1/2/4/8/16 BPC and higher color counts; checked row calculation, errors on truncation or invalid parameters.
- P03-04 mixed filter chains and intermediate cumulative budget; compressed bomb and cancellation do not consume unlimited resources.
- P03-05 filter adapter link/source audit confirms native Ada processing, no external process or temp file.

### Phase 4 — Cross-reference, trailers, object streams and revision resolver

**Depends on:** 2–3. **Spec:** §9.3.

Work:
- Implement bounded header/tail reads, classic and stream index, hybrid/revision merge, effective trailer and generation semantics.
- Implement lazy object resolver, indirect Length, object stream header validation and caches. Detect encryption; skip all decryption.
- Complete public Document.Open/Close first successful structurally valid document (page tree added phase 5).

Acceptance:
- P04-01 minimal classic xref PDF, compressed object/xref streams, W zero/default type, Index subsections, hybrid same-revision conflict.
- P04-02 incremental PDF override and newer free entries shadow old objects; generation mismatch, wrong offset/header, missing key and cyclic Prev/XRefStm rejected.
- P04-03 object-stream N/First/index mismatch, duplicate IDs, out-of-bounds offset, illegal nested stream, cyclic indirect length fail bounded.
- P04-04 encrypted file detected before ordinary decoding; unknown filter and malformed xref distinct statuses.
- P04-05 readable complete linearized fixture and bounded tail/header behavior; document open failure leaves closed state, no full input memory allocation for file.

### Phase 5 — Catalog, page tree and metadata

**Depends on:** 4. **Spec:** §§7, 9.4, 15 metadata.

Work:
- Resolve catalog, page hierarchy/inherited entries, page index and Contents references.
- Implement Pages geometry descriptors, matrix/canonical transforms, metadata Info and raw XMP.
- Validate document counts, page boxes/rotation/UserUnit and page/resource inheritance.

Acceptance:
- P05-01 pages in structural order independent of object number; inherited boxes/rotation/resources and shared resource nodes.
- P05-02 cycles, Count mismatch, malformed rectangles/Rotate/UserUnit, invalid root bounded errors; no dense allocation by Count.
- P05-03 four rotations, nonzero crop/MediaBox origins, nonunit scale, page-coordinate roundtrips and pixel bounding dimensions.
- P05-04 PDFDocEncoding/UTF-16 text metadata, dates with/without timezone, raw XMP limits; untrusted XML not parsed.
- P05-05 public smoke opens/queries pages through stable API; metadata access does not render page.

### Phase 6 — Content compiler, graphics state and display lists

**Depends on:** 5, 3. **Spec:** §§5, 11.

Work:
- Implement closed operator dispatch, typed operand/context validation and content arrays; q/Q, cm, path, color state, marked content, compatibility blocks.
- Implement resource scopes, Form XObjects and BBox/Matrix/CTM handling; typed immutable list with retained resources and source locations. Unsupported later-phase operations explicitly return not implemented, removed as later phases pass.
- Establish visitor and detached snapshot ownership. No generic evaluator or foreign fallback.
- Create operator inventory with one positive and one negative test per operator as implemented.

Acceptance:
- P06-01 simple paths produce expected command sequence and transforms; paint order, path lifecycle, correct clip pending state, q/Q not saving path.
- P06-02 context/arity/type tests, unknown outside BX fails, unknown inside does not mutate state, mismatched text/graphics stacks.
- P06-03 concatenated streams preserve text/graphics state; nested/shared forms/resources, BBox and transforms; cycle/depth errors.
- P06-04 scripts/actions, Type4, external file intent never execute; no document-driven callbacks. Static unaffected content remains valid.
- P06-05 immutable snapshot visitor deterministic and survives document close. Test resource reservations and failed build cleanup.

### Phase 7 — Software path renderer and surfaces

**Depends on:** 6. **Spec:** §§7.3, 12.1, basic 12.2.

Work:
- Implement Geometry/Paths, deterministic curve flattening, fill/stroke/clipping, pixel surface and matrix/grid transformation.
- Implement point/rectangle transforms, grayscale/RGB solid paint and simple alpha foundation; full color/group compositing phase 10.
- Implement whole page/region/Render_Into/thumbnail and same-grid tile rendering skeleton.

Acceptance:
- P07-01 analytic rectangle/triangle pixel vectors, both winding rules with holes, self intersections, cubic shorthand and closure.
- P07-02 all stroke caps/joins, dash phase, miter fallback, nonuniform transforms, zero width and degenerate cases.
- P07-03 clip intersection and state restoration with anti-aliased edges, crop/rotation/UserUnit.
- P07-04 stride/size overflow and short caller buffer rejected before modification; padding canaries, transparent/opaque background and failure cleanup.
- P07-05 concatenate tiles equals whole-image output on solid/clip/path fixtures using same grid, bounded edge and subdivision limits.

### Phase 8 — Font dependency work, encodings and text rendering

**Depends on:** 6–7 and verified textrender upstream extensions. **Spec:** §§4, 5, 11, 13.

Work:
- Complete upstream bounded memory Font loading, raw CFF, CID/glyph mapping and explicit outline completion API; test upstream and pin compatible revision.
- Implement PDF font dictionaries, simple/composite mapping, CMap restricted parser, predefined licensed assets, metrics, standard 14 substitutes and fallback configuration.
- Implement BT/ET and all text state/position/show operations, transformed glyph path rendering and modes 0–7. Preserve positioned cluster data for phase 9.
- Reject Type1 PFA/PFB, Type3, unsupported glyph operations, incomplete fonts; no hint execution.

Acceptance:
- P08-01 no filesystem writes or dynamic path load from embedded fonts; glyph outline and source font bytes bounded; TT composites and CFF raw/CID tests.
- P08-02 all simple encodings/Differences, symbolic cmap rules, Type0 variable length CMaps, Identity-H/V, CIDToGIDMap and W/DW/W2/DW2 vectors.
- P08-03 rendering of embedded TrueType and CFF, base-font substitutions with licensed assets and Font_Substituted, missing glyph and unknown map failure.
- P08-04 Tm/Td/TD/T*, Tj/TJ/quote/double quote, spacing/scale/rise, rotated/vertical text, all rendering modes with clipping and stroke.
- P08-05 hostile font, CMap cycles, malformed metrics, limit exhaustion propagate explicit failure; no partial glyph reported complete. Colorless glyph comparison to independently expected shapes.

### Phase 9 — Text extraction and geometry

**Depends on:** 8. **Spec:** §§13.3, 14 extraction.

Work:
- Decode ToUnicode and fallback mapping, multi-scalar ligatures and UTF validation. Preserve mapping confidence, glyph clusters, baseline and quads.
- Implement source-order and heuristic extraction, words/lines, spaces, ActualText and rectangular selection extraction; document ambiguous reading order.
- Include invisible OCR text; filter hidden optional content according to state when phase 12 completes.

Acceptance:
- P09-01 exact Unicode extraction of Latin/CJK/RTL/vertical fixtures, surrogate pairs, ligatures, ActualText spans, bfrange arrays/sequential maps.
- P09-02 incorrect/missing ToUnicode falls back only to verified maps, otherwise U+FFFD/Incomplete_Text; successful render not confused with successful extraction.
- P09-03 cluster and original glyph quads match positioned glyphs under transforms and page rotation; ligature range granularity and invisible text selection.
- P09-04 extraction cap, invalid Unicode input, bounded reading-order work, cancellation; no fabricated text.

### Phase 10 — Raster images and scanned documents

**Depends on:** 3, 6–7 and approved jpeglib adapter. **Spec:** §10.2, §12 mask foundation.

Work:
- Add DCT adapter, CCITT group 3/4 decoder and typed sample decode pipeline, explicit Decode mapping, masks, image interpolation.
- Implement inline BI/ID/EI grammar and Image XObjects; size validation before decode/paint.
- Enable real scanned JPEG/CCITT pages, no OCR. General group/soft-mask composition final in phase 11.

Acceptance:
- P10-01 grayscale/RGB and CMYK JPEG baseline/progressive independent references, color-transform and mismatch tests.
- P10-02 CCITT K modes, byte align, rows/end-of-block and BlackIs1; corrupted Huffman/run/reference lines bounded.
- P10-03 1/2/4/8/16-bit sampled Flate images with predictors, decode reversal, indexed lookup, image stencil and color-key explicit masks.
- P10-04 inline image EI-like payload sequence, chained filters, ambiguous/truncated inline rejected without mis-parsing next operator.
- P10-05 oversized image dimensions, decoder output sample mismatch and bomb budget; render under transform+clip, full/tile consistency. Unsupported JPX/JBIG2 visible failure.

### Phase 11 — Complete V1 color, functions, patterns and transparency

**Depends on:** 7, 10. **Spec:** §12.

Work:
- Implement color spaces and default overrides, finite functions 0/2/3, axial/radial shading, tiling/shading patterns.
- Complete supported ExtGState, color and alpha conversion, common blend modes, transparency groups (isolated/nonisolated/knockout) and soft masks. Separate device approximation flags.
- Integrate with earlier text/stroke/image pipelines, enforce pattern/function/group budgets.

Acceptance:
- P11-01 each space/Decode/Indexed mapping and CalGray/CalRGB/Lab test numerical references; ICC alternate flags and unsupported color spaces explicit.
- P11-02 function sample interpolation and stitching boundaries, axial/radial Extend, pattern step/matrix/bbox and uncolored paint, correct clipping; Type4 rejected.
- P11-03 all listed separable blend modes independent expected alpha vectors, overlapping group/knockout/nonisolated backdrops and luminosity/alpha masks.
- P11-04 overprint/unsupported transfer/nonseparable blending policy, cyclic functions/patterns/groups, tiling stress and bounded intermediates.
- P11-05 combine font path, image masks, soft mask and vector clips in same page; full/tile render oracle, no seams; document approximation flags.

### Phase 12 — Outlines, labels, links, annotations, form data and optional content

**Depends on:** 5, 6, 8, 11. **Spec:** §§5, 15.

Work:
- Implement bounded name/number trees, destinations, page labels, outlines, internal navigation and inert URI descriptors.
- Implement static annotation/Widget appearances, form field inspection; handle view/print visibility, AP/AS and transformation. No synthetic dynamic form features.
- Implement supported OCG/OCMD default visibility across marked content, XObjects, annotations and extraction. Ignore automatic actions and report presence.

Acceptance:
- P12-01 named/directed XYZ/Fit variants and rotated-page link quads, number-tree labels, nested bookmarks with missing/cyclic references.
- P12-02 static normal appearances selected correctly, AP/AS/Mats/BBox transformed into annotation Rect, visible vs hidden vs nonprinting flags.
- P12-03 field hierarchy and stored values, no form execution/submit, missing required appearance explicit; signature not marked authenticated.
- P12-04 OCG BaseState/ON/OFF and four OCMD policies, hidden extraction behavior, unsupported VE/default usage causes explicit failure.
- P12-05 files with JavaScript, OpenAction, Launch, URI, remote GoTo, XFA and attachment requests produce no I/O/actions (inert diagnostics), static unaffected content correct.

### Phase 13 — Search, selection and consumer-facing APIs

**Depends on:** 9, 12. **Spec:** §§7, 14.

Work:
- Implement page/document search, literal and normalized/case-fold options, source cluster maps, whole word when applicable, bounded results and continuation.
- Implement hit-test, contiguous selection and rectangular mode, canonical geometry conversion and public smoke/examples.
- Complete API documentation and sample CLI *development examples* for render-to-raw PPM or RGBA to caller-chosen path, metadata display and text extraction. Core remains read-only; any example writing file is explicitly consumer-initiated. No new runtime CLI product.

Acceptance:
- P13-01 case folds with expansions, NFC variants, whitespace options, whole-word, ligatures/ActualText, original quads and source mapping.
- P13-02 RTL/vertical/rotated selection and multiple columns with documented heuristic; hidden optional content default excluded, invisible OCR layer included.
- P13-03 range validation, empty query, caps/truncation/continuation, cancellation and repeated query determinism.
- P13-04 external public_api_smoke uses only public packages for open/render/thumbnail/extract/search/link/close. No GUI dependencies.

### Phase 14 — Tasking, cache, tile and cancellation hardening

**Depends on:** 7–13. **Spec:** §§8, 11.2, 16.

Work:
- Implement limited concurrent operation context, protected reservation and cache lifecycle, in-flight handling or safe duplicate work, bounded eviction.
- Complete tiled rendering for groups/masks/patterns and consistent global pixel grid. Measure baseline single vs multithread; optimize only after correctness.
- Audit cancellation and deadlines at each subsystem and upstream adapter; document cooperative behavior.

Acceptance:
- P14-01 concurrent render/extraction on same and multiple documents, repeated page and resource reuse produce same output as serial.
- P14-02 force cache pressure, active pin prevents invalidation, reservation accounting includes all intermediate/output owners; failed allocation releases reservations.
- P14-03 cancellation at operation boundaries, decode/font/raster loops and waiting, no hung tasks or poisoned cache; close after join and detached snapshots still valid.
- P14-04 stitch tiles equals full output on complex rotated/transparency/shading/image/text pages; varied tile sizes, edges and alignment.
- P14-05 aggregate limits and maximum active tasks enforced; tracing lock acquisition confirms no long work/callback under lock.

### Phase 15 — Security, corpus, robustness, compatibility and quality

**Depends on:** all functionality phases. **Spec:** §§1–5, 8, 17.

Work:
- Inventory every public/private parser/filter/operator path against subset and security matrices. Add adversarial fixture corpus, Ada fuzz generator and reproducible failing-case storage. Test unsupported vs malformed vs cancelled vs limit statuses.
- Review dependency purity including transitive link closure and font assets; verify no path/network/process/document-action paths from core. Use a test source and trusted fake font provider recording every access; exercise hostile files and canary external resources.
- Run at least minimum fuzz and coverage gates; proof, compiler checks and cross-platform validation. Expand positive corpus with ordinary office/browser/book/scanned/Unicode documents within scope. Record reviewed visual baselines and expected unsupported reasons; no cherry-picking only working pages.
- Evaluate memory budgets, cumulative work and cancellation granularity; tune justified defaults, document measured results and actual unavoidable limitations.

Acceptance:
- P15-01 every matrix feature has acceptance mapping and no unsupported stub marked supported; unsupported features reliably distinguish visible use.
- P15-02 10,000+ deterministic adversarial inputs plus directed cycle/bomb/overflow/invalid font/image/cancel cases. No unhandled runtime exceptions, hangs, unexpected side effects, resource leaks or false Complete.
- P15-03 90% line coverage, applicable SPARK check/prove and all AUnit paths; no waived native dependency or scripting rules.
- P15-04 representative corpus manifests with reviewed per-page outcome and text/pixel baselines, regressions logged/fixed; no unsupported format falsely advertised.
- P15-05 verified Linux/Windows/macOS lanes (or release blocked pending unavailable mandated platform); documented results, not inferred success.

### Phase 16 — Documentation, release and integration readiness

**Depends on:** 15 and upstream approved revisions. **Spec:** §§1, 4, 6, 17.

Work:
- Finalize README, GNATdoc, Architecture, PDF_Subset, Diagnostics/Errors, Security, AI_Guide, API_Cheatsheet, Quickstart, examples, dependency/corpus licenses and roadmap.
- Run tools/bin/check_all from fresh build/staged release manifest without local pins. Ensure examples and public API smoke compile and run from external consumer perspective without GUI/foreign PDF libraries.
- Run normal ada_quality measurement and project_tools-based release verification. Assess remaining indicators; resolve blockers.
- Produce release-readiness evidence and stage approved source package. Do not publish, push, tag or modify other projects without separate user authorization; upstream dependency changes required by this plan are developed/reviewed in their own project context.

Acceptance:
- P16-01 all prior mandatory phase acceptance IDs pass in fresh validation/release lanes, no skipped required tests, repeatable fixture generation and GNATdoc warnings resolved.
- P16-02 release manifest resolves actual compatible native dependencies; no forbidden file types/link libs, licenses and font/CMap notices complete.
- P16-03 documented sample external caller renders and extracts on supported systems; pure core independently buildable. User can integrate guikit, Files or Search without changes to required architecture.
- P16-04 release report includes exact revisions, versions, commands, actual coverage/proof/fuzz counts, corpus outcomes, platform lanes, known exclusions and outstanding risks.
- P16-05 if any gate fails, state not release-ready with explicit blocking tasks; never manufacture passed status.

## 19. Requirements-to-phase coverage and definition of done

| Requirement group | Implementing phases | Acceptance IDs |
|---|---|---|
| R01 Native Ada, toolchain/lifecycle/quality | 1, 3, 8, 10, 15–16 | P01-01–05, P03-05, P15-03, P16-01–04 |
| R02 Bounded sources/object syntax | 2, 4 | P02-01–05, P04-01–05 |
| R03 Cross references/objects/revisions/encryption rejection | 3–4 | P03-01–05, P04-01–05 |
| R04 Page tree/geometry/metadata | 5 | P05-01–05 |
| R05 No scripts/external actions/resources | 1, 6, 8, 11–12, 15 | P06-04, P08-05, P11-02, P12-05, P15-02–03 |
| R06 All supported graphics operators/display lists | 6–8, 10–12 | P06-01–05, P07-01–05, P08-04, P10-04, P11-01–05, P12-04 |
| R07 Filters/images/scans | 3, 10 | P03-01–05, P10-01–05 |
| R08 Fonts/encoding/glyph metrics | 8 | P08-01–05 |
| R09 Unicode/text behavior | 8–9, 13 | P08-02–04, P09-01–04, P13-01–04 |
| R10 Vector graphics/compositing/tiles | 7, 11, 14 | P07-01–05, P11-01–05, P14-04 |
| R11 Navigation/static appearance/optional content | 12 | P12-01–05 |
| R12 Search and selection public APIs | 13 | P13-01–04 |
| R13 Tasking/cancellation/limits | 1–15 | P01-03, P02-02–04, P03-04, P04-03, P08-05, P10-05, P11-04, P14-01–05, P15-02 |
| R14 Release/test/doc evidence | 15–16 | P15-01–05, P16-01–05 |

The V1 library is done only when all following are true:

- Every mandatory supported feature and operator is implemented (not a stub, placeholder, unsupported response disguised as coverage, or another program invoked).
- A supported document can be opened locally, page independently compiled, rendered fully at arbitrary supported zoom/region, searched and selected through public APIs according to the profile.
- Unsupported or malformed input, active content and resource exhaustion are handled exactly as documented, with distinguishable status and no execution.
- Foreign PDF/font/codec engines, scripting support and document-driven I/O are absent from actual runtime build and load paths.
- Tests, proof applicability, 90% coverage, adversarial corpus, native dependency verification and platform release gates pass with real evidence.
- All source, tests, fixtures, docs, licenses and examples are present and checked. Upstream extensions are available as tested dependencies.
- All public packages have GNATdoc and consumer-level examples; no private type leakage. README truthfully states known scope and incomplete cases.
- No unresolved critical/high security issue or missing required functionality. Quality measurements and any justified exclusions remain visible for ongoing project monitoring.

## 20. Future extensions (not V1 commitments)

Potential future features, subject to separate specifications: native JPEG 2000/JBIG2, embedded Type 1 and possibly bounded Type 3 graphics-only glyph handling, richer ICC/spot-color handling, password-based PDF security handlers using cryptolib, signature inspection/validation, deeper tagged PDF navigation, advanced text reading-order algorithms and optional GUI integrations. None may introduce scripting, executable actions or document-controlled external resource access. Do not pre-build these systems or speculative abstractions in V1.

Potential consumers:
- A PDF viewer using guikit; consume RGBA tiles, text selection geometry and static link/outline data.
- Files for PDF thumbnails, metadata and preview; no direct coupling.
- Search for bounded text indexing of local PDFs using read-only APIs.
- A printing/export consumer selecting resolution and background, responsible for destination I/O.

This specification is for implementation, not evidence that the project has already been implemented or that the proposed dependency extensions exist. Each phase must establish that evidence in the repository before its acceptance gate is closed.
