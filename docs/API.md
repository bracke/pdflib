# Public API

Generated reference: `alr exec -- gnatdoc -P docs/public_docs.gpr` (phase 16). Implemented public packages:

| Package | Purpose |
|---|---|
| `Pdflib` | `Byte`, `Byte_Array`, `Byte_Count`, `Status`, `Version`, opaque `Session_Handle` |
| `Pdflib.Limits` | `Limit_Profile`, `Default_Profile`, `Maximum_Profile`, `Validate` |
| `Pdflib.Diagnostics` | codes, severity, `Diagnostic`, `Diagnostic_List`, quality flags |
| `Pdflib.Contexts` | shared accounting context: `Create`, `Destroy`, live/peak/active queries |
| `Pdflib.Cancellation` | task-safe `Token`: `Request`, `Is_Requested`, `Reset` |
| `Pdflib.Documents` | `Document`: `Open_File`, `Open_Memory` (shared context or private limits), `Close`, version, revisions, open diagnostics, live bytes |
