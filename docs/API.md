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
| `Pdflib.Navigation` | `Find_Destination`, `Get_Outline`, `Get_Page_Label`, `Get_Links` (canonical rects and quads), `Get_Features` (active content and attachments, never run); inert `Destination` and `Link_Target` values |
| `Pdflib.Annotations` | `Get_Annotations`: subtype, canonical rectangle, flags, text, appearance state, actions |
| `Pdflib.Forms` | `Get_Fields`: AcroForm hierarchy, inherited type/flags/values (passwords withheld), widget counts, signature presence; `Form_Info` |
| `Pdflib.Documents` | `Document`: `Open_File`, `Open_Memory` (shared context or private limits), `Close`, version, revisions, open diagnostics, live bytes |
