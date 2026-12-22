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
