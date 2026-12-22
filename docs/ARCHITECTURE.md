# Architecture

```text
Caller
  -> Documents / Pages / Metadata / Outlines / Links / Annotations
       -> Source -> Lexer -> Object Parser -> Xref -> Object Resolver
       -> Catalog / Page Tree -> Resource Resolver
  -> Display_Lists / Rendering / Text / Search / Selection
       -> Content compiler -> typed graphics and text records
            -> Filters / Image decode (zlib, jpeglib adapters)
            -> Fonts / Encodings / CMaps (textrender adapter)
            -> Geometry / Colour / Functions / Compositing
       -> immutable display list + glyph/cluster geometry
            -> software rasterizer -> pixel surface or tile
            -> text layout -> extraction / search / selection
```

## Accounting and lifetime

`Pdflib` (private part) holds a reference-counted `Session_Handle` to a protected account (live bytes,
peak, concurrent operations, admission). A `Contexts.Context` owns one handle; documents, snapshots and
owned outputs copy it, so destroying the caller's context closes admission but leaves holders valid.
`Internal.Budgets.Pool` reserves bytes against an owner ceiling and the session total and releases on
finalization. `Internal.Budgets.Operation` scopes one call: a concurrency slot, a work pool, work units,
cumulative decoded bytes, cancellation and diagnostics.

Locks are held only inside protected operations of a few instructions; no I/O, decoding, rendering or
caller code runs under a lock. Lock order: account objects are leaves; no protected operation calls
another protected object.

## Package rules

Public packages are `Pdflib.*`; implementation is `Pdflib.Internal.*` (a private package whose children
are visible only to Pdflib descendants). Format-neutral geometry, rasterization and adapters never depend
on public document facades.

## Rendering

The content compiler (`Internal.Content`) turns one page into an immutable display list of typed commands.
It resolves resources, fonts (through the textrender adapter), images (through the per-document image
cache, `Internal.Image_Cache`) and optional content. The renderer (`Internal.Render_Engine`) executes a
list against a device matrix and a pixel region:
- it flattens paths and fills spans with supersampled coverage (1, 4, 16 or 64 samples per pixel);
- it composites transparency groups and soft masks in floating point;
- it quantizes to the caller's format.

A whole render is composed in bands of at most 1,048,576 pixels, so its working memory does not grow with
the output size. A tile is the same computation for one region, which is why tiles and whole renders agree
bit for bit.

## Text

Glyph runs in the display list carry codes, widths, Unicode mappings and page-space geometry. `Text`
derives clusters from them, then lines, blocks and a heuristic reading order. Directions are clustered,
right-to-left runs are reordered, and columns and vertical CJK are handled; the rules are documented in
the `Pdflib.Text` specification. `Search` normalizes the extracted text with `Internal.Unicode` (UCD
17.0.0: canonical decomposition and composition, simple and full case folding) and maps matches back to
clusters. `Selection` works on clusters, so a ligature or an ActualText span is selected whole.

## Test-only hooks

`Internal.Cancellation_Hooks` (cancel at the N-th poll of a token) and `Internal.File_Audit` (record every
path the library opens) let tests observe exact behaviour. Until a test arms one, it costs a single atomic
read. Neither is reachable from public packages.
