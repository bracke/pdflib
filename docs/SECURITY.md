# Security policy

pdflib treats every document as hostile input.

- **No execution.** Content streams are compiled from a closed operator table into typed records. No
  JavaScript, actions, TrueType bytecode, PostScript, XFA, XML processing or
  plugin callbacks exist in the code base; `tools/check_all` scans the library for forbidden tokens
  (imports, process launch, sockets, file creation, environment access).
- **Calculator functions are arithmetic.** A type 4 function (SPECIFICATION D66) is a formula, not a
  script: `Internal.Calculators` compiles it into steps of a closed table of 42 operators that only
  compute with numbers. The language has no names, definitions, strings, files or loops; steps jump
  forwards only, so a run ends after at most 4,096 of them. The text (65,536 bytes), nesting (32) and stack
  (100 values) are bounded, every operand is checked, and arithmetic never raises. Any other word makes the
  function malformed. PostScript itself (XObjects, Type 1 font programs) is still never run.
- **No document-originated I/O.** Only the caller opens a file. External stream references, file
  specifications, URIs and attachments are reported as inert data. The only files pdflib opens are the
  caller's document, from the caller's standard-font directory the 14 fixed substitute names, and the CJK
  font files the caller names with `Documents.Set_CJK_Font` (whose header that call reads; SPECIFICATION
  D31); the test "P15-02 file audit" records every open while hostile documents (external /F streams, Launch,
  GoToR, URI, embedded files, path-like font and CMap names, every fuzz seed and regression) are
  processed beside decoy files, and fails on any other path.
- **Bounded resources.** Every byte the library holds is reserved first against a per-owner ceiling and
  the context total (`Pdflib.Limits`, `Pdflib.Contexts`). Failures release reservations through
  finalization. Limits cannot be disabled.
- **Checked arithmetic** for all sizes and offsets (`Pdflib.Internal.Checked_Arithmetic`, proved with
  GNATprove).

## Work-unit charging table

Every operation has one work counter (`Pdflib.Internal.Budgets.Operation`, default ceiling 200,000,000
units). Nested calls charge the same counter; it never resets within an operation. Cancellation and the
deadline are polled at least every 4,096 units and at each stream block and major allocation.

| Activity | Charge |
|---|---|
| Source read | 1 per 4,096 bytes read (minimum 1 per read) |
| Lexer token | 1 per token, plus 1 per 64 bytes of token |
| Object visit (resolve, container entry) | 1 |
| Cross-reference entry | 1 |
| Filter output | 1 per 256 decoded bytes, each stage |
| Content operator | 1, plus 1 per operand |
| Path segment (incl. flattened) | 1 |
| Scanline span | 1 per span, plus 1 per 64 pixels covered |
| Image sample | 1 per 64 samples decoded or resampled |
| Glyph placement (each shown code) | 1 |
| Glyph outline point | 1 |
| Font cmap inversion (text of fonts without ToUnicode) | 1 per glyph, plus 1 per code read (codes bounded by `CMap_Entries`) |
| Text extraction | 1 per shown glyph; 1 per output character and per text scalar; reading order: 3·n·⌈log₂ n⌉ for its sorts (n glyphs and spans) and 1 per segment–block comparison; 1 per character for words |
| Function evaluation | 1 per evaluation, plus 1 per sample touched; a calculator function (SPECIFICATION D66) 1 per byte of its text when read, and for each colour or mask value it computes 1 plus 1 per 16 steps |
| Mesh shading (SPECIFICATION D29) | build: 1 per value stored (coordinates, colours), mesh and lattice rows reserved as work while read; render: 1 per pixel centre tested in a triangle's bounds, 64 per patch subdivision, 4 per pixel composited; triangles and patch pieces bounded by `Shading_Pieces` |
| Text normalization / search | per page: 1 per 16 scalars of its text normalized, 1 per 16 normalized scalars matched and 1 per 16 at the end (plus its build and extraction); normalization storage (48 bytes per scalar) reserved as work; results (64 bytes per match, 80 per quad, 4 per character) charged to the session |

Memory owned by an open document is charged to its document pool (`Document_Live_Bytes`): the memory
source copy, 96 bytes per index entry, and the object cache (`Cache_Bytes`), which holds validated objects
(their `Footprint`) and decoded object-stream indexes (data plus 16 bytes per member). When the cache is
full, objects are still returned but not cached. A file source holds no copy of the file.

A render reserves, as operation work, its output (width × height × bytes per pixel) and one band of
32-bit float RGBA working memory of at most 1,048,576 pixels (16 MiB); larger outputs are composed
band by band in whole rows (each band is exactly a tile, so the pixels do not depend on the band
height), plus clip and group layers of the band. A 300 DPI A4 page (8.7 million pixels) therefore fits
the default `Operation_Work_Bytes` of 1 GiB (256 MiB in the plan; SPECIFICATION D27); the default `Output_Pixels` (32 million) refuses 600 DPI
A4. Larger outputs are rendered as caller tiles (`Render_Tile`, `Render_Into`).

Subsystems are added to this table as they are implemented; a subsystem is not enabled without its row.

## Reporting

Report vulnerabilities privately to the maintainer listed in `alire.toml`.

### Checked reader boundary

Open_Source borrows a trusted, caller-selected reader. Its only inputs from the
parser are a bounded offset and an output slice of at most 65536 bytes. The
provider owns its synchronization and stable file handle. It must fail closed
on a short read, an unverifiable revision or a changed source. It must outlive
the document and never reenter it. Open checks currency before and after parsing.
Queries check currency at admission. A caller must check again before accepting
results because mutation can occur during work or a cache hit. Version metadata
cannot guarantee a snapshot against hostile concurrent writes.

Fingerprint charges one work unit per 64 input bytes rounded up, reserves its
4096-byte buffer and SHA-256 state against the query budget, and polls at each
chunk. It hashes the held bytes including encryption and damage, returns no
partial digest and refuses untracked file sources.
