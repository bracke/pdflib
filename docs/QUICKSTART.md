# Quickstart

The complete program is `examples/src/pdf_quickstart.adb`. It uses only public packages, and `check_all`
runs it on a corpus document (lane P16-03), so it stays correct as the API changes.

```sh
alr --chdir examples build
examples/bin/pdf_quickstart document.pdf share/fonts/urw-base35
```

The second argument is optional: a directory holding the URW base35 fonts, used only for fonts the document
does not embed.

## 1. Open

```ada
Pdflib.Documents.Open_File (Doc, Path, Pdflib.Limits.Default_Profile, Result);
```

`Open_File` reads the file, finds the cross-reference data and the page tree, and stops there: pages are
compiled only when asked for. Every call returns a `Pdflib.Status`. Anything other than `Success` comes with
diagnostics (`Doc.Open_Diagnostics` here; a `Messages` parameter elsewhere) whose `Identifier` is a stable
name such as `pdf.syntax.xref_cycle`. An encrypted document opens when its password is passed as
`Password`; without the right one `Open_File` returns `Password_Required`. `docs/ERRORS.md` explains
every status.

Damaged files (a wrong `startxref`, a broken cross-reference table, junk before `%PDF-`, wrong stream
lengths, a broken page tree) are repaired while they open, each repair reported as a `pdf.repair.*`
warning; `Doc.Was_Repaired` says whether one was needed. Pass `Repair => False` to have such files fail
with `Invalid_Document` instead.

The limit profile bounds memory, work, nesting depth and output size. `Default_Profile` suits ordinary
documents and untrusted input alike; a field can be raised up to `Maximum_Profile`. To share one memory and
concurrency account between several documents, create a `Pdflib.Contexts.Context` and open with it.

## 2. Build a display list

```ada
Pdflib.Display_Lists.Build (List, Doc, 1, Messages, Result, Pdflib.Display_Lists.Best_Effort);
```

A display list is page 1 compiled once into typed drawing commands. It is immutable, independent of the
document (it survives `Close`), and can be rendered and extracted by several tasks at once.

- `Strict` (the default) fails with `Unsupported_Feature` when the page uses something pdflib cannot draw.
- `Best_Effort` leaves that content out, returns `Incomplete_Rendering`, and says what was left out in
  warnings and quality flags (`Unsupported_Visible_Content`, `Font_Substituted`, `Approximate_Colour`, ...).

A malformed page is `Invalid_Document` in both modes.

## 3. Render

```ada
Pdflib.Rendering.Render (List, 72.0, Surface, Messages, Result);
Pixel := Surface.Pixel (X, Y);   --  premultiplied RGBA, row 0 at the top; opaque white background
```

`Render` draws the whole page at a resolution. `Render_Tile` draws one pixel rectangle of any device
matrix, bit-identical to the same pixels of a whole render. `Render_Into` writes into a caller buffer, and
`Thumbnail` fits the page into a box. Page geometry is in `Pdflib.Pages`: `Count`, `Get` (boxes, rotation,
UserUnit) and `Pixel_Size`.

## 4. Extract text

```ada
Pdflib.Text.Extract (List, Text, Messages, Result);
Put_Line (Pdflib.Text.UTF_8 (Text));
```

The text comes out in heuristic reading order, with a quad, baseline and source for each cluster. A glyph
whose Unicode value nothing defines becomes U+FFFD, and the result is `Incomplete_Text`.
`Pdflib.Search.Find` searches a page range, and `Pdflib.Selection` hit-tests and selects ranges on an
`Extracted_Text`.

## 5. Close

```ada
Doc.Close;
```

Display lists, surfaces and extracted text remain valid. Memory is released when they are finalized.

## Cancellation

Every long call takes an optional `Cancel => Token'Access`. Another task calls
`Pdflib.Cancellation.Request (Token)`, and the call returns `Cancelled` soon after with no partial result.
