# Status values and diagnostics

Every public operation returns a `Pdflib.Status`; diagnostics give the cause.

| Status | Meaning |
|---|---|
| Success | Fully supported semantics; check quality flags for approximations |
| Invalid_Argument / Invalid_State | Caller error: argument out of domain, or wrong object state |
| IO_Error | The caller's source could not be read |
| Invalid_Document | Syntax or structure violation |
| Unsupported_Version / Unsupported_Feature | Outside the V1 profile |
| Encrypted_Document | Encrypted with a security handler, version or revision pdflib does not support |
| Password_Required | Encrypted; the password given (or the empty one) opens it neither as the user nor as the owner |
| Resource_Limit_Exceeded | A limit in `Pdflib.Limits` was reached |
| Cancelled | Token or deadline |
| Internal_Error | Consistency failure inside pdflib; please report |
| Incomplete_Rendering / Incomplete_Text | Best-effort result with reported omissions |
| Output_Too_Small / Truncated_Results | Caller buffer or result cap |

Diagnostic identifiers are `pdf.<group>.<code>` (see `Pdflib.Diagnostics.Identifier`); they never change
once released. Diagnostics never carry document strings, paths or URIs.

A diagnostic holds its code (`Id`), its severity (`Level`) and optional location fields. Each field is
set when the library knows it where the diagnostic arises, and is `No_Value` (`No_Operator` for the
operator) otherwise:

| Field | Meaning |
|---|---|
| `Page` | 1-based page of the page query, build, render, extraction or search step |
| `Object_Number`, `Generation` | the indirect object being parsed, decoded or run (a content stream, form XObject, image, font or object stream), or the object a code names: the missing reference for `Object_Missing`, the node for `Page_Tree_Invalid` and `Page_Count_Mismatch`, the page for its own `Page_Box_Invalid` and `Resource_Missing` |
| `Offset` | a byte position: in the source file when there is no object; in the object's decoded data for content streams, forms and object-stream members; in its encoded data for filter codes |
| `Operator` | the content operator being run, padded to three characters with spaces |
| `Argument_Count`, `Arguments` | per-code integers: `Page_Count_Mismatch` gives pages found, then the declared `/Count`; annotation `Active_Content_Present`, `Attachment_Present` and `Object_Malformed` give the 1-based position in `/Annots` (for link annotations, `Object_Malformed` gives the same position); the repair codes below give theirs |

Caller errors (invalid arguments, admission refusals, call limits) usually carry no location. An
annotation appearance failure that Best_Effort turns into a warning keeps its location inside the
appearance and adds the annotation's `/Annots` position as argument 1. Five codes are reserved and
never emitted: `Invalid_Call_State`, `Source_Short_Read`, `Source_Length_Changed`,
`Colour_Approximated`, `Transparency_Unsupported`. `Signature_Present` is information from
`Signatures.Get_Signatures` (SPECIFICATION D40). The `Pdflib.Diagnostics`
specification describes when each code is emitted.

## Repair

Documents open with `Repair => True` by default (SPECIFICATION D28). Each repair is a warning in group
`repair`; `Documents.Was_Repaired` tells whether one was applied at open. The failure a repair replaced
stays in the open diagnostics as a warning; when nothing usable is found, the original failure is
reported unchanged. With `Repair => False` none of these is emitted and damaged files fail as the
classification below says.

| Code (`pdf.repair.*`) | When | Location and arguments |
|---|---|---|
| `Xref_Reconstructed` | the cross-reference data failed to load, or an entry did not point at its object | `Offset`: where loading failed, if known; argument 1: objects the scan found; argument 2: 1 when the whole index was rebuilt, 0 when only inconsistent entries were replaced |
| `Header_Offset_Applied` | `%PDF-` starts after offset 0, within the first 1,024 bytes | `Offset`: the header position; argument 1: 1 when offsets were read relative to it, 0 when as written |
| `Stream_Length_Repaired` | a stream's /Length did not lead to `endstream` (emitted where the stream is read) | `Object_Number`, `Generation`: the stream; `Offset`: its data start; argument 1: the length used; argument 2: the declared /Length, or -1 when unusable |
| `Page_Tree_Rebuilt` | the page tree was missing or broken; the pages are the page objects in file order | argument 1: pages found; argument 2: pages that had no MediaBox and got US Letter |
| `Stream_Truncated_Kept` | Best_Effort only: Flate or LZW data ended or broke; the bytes before were kept | `Object_Number`, `Generation`: the stream; `Offset`: position in its encoded data; argument 1: decoded bytes kept |
| `Duplicate_Key_Repaired` | a dictionary repeats a key; its last value is used (emitted where the object is read, D67) | `Object_Number`, `Generation`: the object holding it; `Offset`: the first repeated key; argument 1: repeated entries in the dictionary |

Quality flags: Active_Content_Ignored,
Font_Substituted, Unmapped_Text, Approximate_Colour, Unsupported_Visible_Content,
Unavailable_Static_Appearance, Heuristic_Reading_Order, ICC_Profile_Not_Applied.

## Output intents

When DeviceCMYK would be converted through the document's CMYK output intent (SPECIFICATION D30) and an
intent's four-channel profile cannot be used, the build goes on with the next intent or the naive
formula and records a warning naming the profile stream's object: `Resource_Invalid` (malformed, empty,
/N 4 over another data space, or undecodable stream data), `Colour_Space_Unsupported` (a profile kind the
ICC reader does not read) or `Limit_Exceeded` (its tables exceed Function_Samples; here a warning, not
Resource_Limit_Exceeded). A malformed /OutputIntents array or entry is an `Object_Malformed` warning.
Every build that uses the intent reports the same warnings.

## Classification

One rule decides between the failure statuses; "P15-02 directed" asserts the exact status and
diagnostic of each case below, and the fuzz harness checks that every failure carries an error
diagnostic and that Success never does.

| Cause | Status | Examples (diagnostic) |
|---|---|---|
| The bytes break ISO 32000 | Invalid_Document | xref or page-tree cycle (`xref_cycle`, `page_tree_invalid`), form recursion (`object_cycle`), number overflow (`number_out_of_range`), short image data (`image_invalid`), corrupt JPEG (`filter_data_corrupt`), a malformed glyph program in a Strict build (`font_invalid`), an operator outside its context (`operator_context_invalid`; a page-level `n` is only a warning, SPECIFICATION D11) |
| Valid PDF that pdflib does not implement | Unsupported_Feature | JPEG 2000 Part 2 features (`filter_unsupported`), unknown filter (`filter_unknown`), DeviceN of more than eight colorants (`colour_space_unsupported`), drawing a font without a usable program (`font_unsupported`) |
| A configured limit, however valid the document | Resource_Limit_Exceeded | decompression bomb, nesting, graphics-state depth, operator count, image dimensions, a finite page box or coordinate beyond `Page_Coordinate_Magnitude` (`limit_exceeded`) |
| The caller's token or deadline | Cancelled | `operation_cancelled` |
| /Encrypt with an unsupported handler, version, revision or crypt filter | Encrypted_Document | `encryption_present` |
| A malformed encryption dictionary; malformed AES data where it is read | Invalid_Document | `encryption_malformed`, `decryption_failed` |
| A wrong or missing password | Password_Required | `password_incorrect`, `password_missing` |
| /Perms contradicting /P or /EncryptMetadata (revision 6) | Success, with a warning | `permissions_inconsistent` |

Changed in phase 15: a finite page box value (or a box scaled by UserUnit) beyond
`Page_Coordinate_Magnitude` is Resource_Limit_Exceeded, as the limit is configurable (a non-finite value
stays Invalid_Document); a glyph whose program is malformed is Invalid_Document in a Strict build
(Best_Effort omits the glyph with Incomplete_Rendering, as before); an explicit destination that cannot
be read inside an outline is an invalid destination with a warning, not a failed outline.
