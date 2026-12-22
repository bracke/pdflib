# Status values and diagnostics

Every public operation returns a `Pdflib.Status`; diagnostics give the cause.

| Status | Meaning |
|---|---|
| Success | Fully supported semantics; check quality flags for approximations |
| Invalid_Argument / Invalid_State | Caller error: argument out of domain, or wrong object state |
| IO_Error | The caller's source could not be read |
| Invalid_Document | Syntax or structure violation |
| Unsupported_Version / Unsupported_Feature | Outside the V1 profile |
| Encrypted_Document | Effective trailer has /Encrypt |
| Resource_Limit_Exceeded | A limit in `Pdflib.Limits` was reached |
| Cancelled | Token or deadline |
| Internal_Error | Consistency failure inside pdflib; please report |
| Incomplete_Rendering / Incomplete_Text | Best-effort result with reported omissions |
| Output_Too_Small / Truncated_Results | Caller buffer or result cap |

Diagnostic identifiers are `pdf.<group>.<code>` (see `Pdflib.Diagnostics.Identifier`); they never change
once released. Diagnostics carry offsets, object numbers, page indices, operator names and up to four
integer arguments, never document strings, paths or URIs. Quality flags: Active_Content_Ignored,
Font_Substituted, Unmapped_Text, Approximate_Colour, Unsupported_Visible_Content,
Unavailable_Static_Appearance, Heuristic_Reading_Order, ICC_Profile_Not_Applied.
