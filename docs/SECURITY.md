# Security policy

pdflib treats every document as hostile input.

- **No execution.** Content streams are compiled from a closed operator table into typed records. No
  JavaScript, actions, Type 4 calculator functions, TrueType bytecode, PostScript, XFA, XML processing or
  plugin callbacks exist in the code base; `tools/check_all` scans the library for forbidden tokens
  (imports, process launch, sockets, file creation, environment access).
- **No document-originated I/O.** Only the caller opens a file. External stream references, file
  specifications, URIs and attachments are reported as inert data.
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
| Function evaluation | 1 per evaluation, plus 1 per sample touched |
| Text normalization / search | per page: 1 per 16 scalars of its text normalized, 1 per 16 normalized scalars matched and 1 per 16 at the end (plus its build and extraction); normalization storage (48 bytes per scalar) reserved as work; results (64 bytes per match, 80 per quad, 4 per character) charged to the session |

Memory owned by an open document is charged to its document pool (`Document_Live_Bytes`): the memory
source copy, 96 bytes per index entry, and the object cache (`Cache_Bytes`), which holds validated objects
(their `Footprint`) and decoded object-stream indexes (data plus 16 bytes per member). When the cache is
full, objects are still returned but not cached. A file source holds no copy of the file.

Subsystems are added to this table as they are implemented; a subsystem is not enabled without its row.

## Reporting

Report vulnerabilities privately to the maintainer listed in `alire.toml`.
