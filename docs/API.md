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
| `Pdflib.Documents` | `Document`: `Open_File`, `Open_Memory` (shared context or private limits), `Close`, version, revisions, open diagnostics, live bytes |
