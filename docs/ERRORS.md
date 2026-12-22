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
once released. Diagnostics never carry document strings, paths or URIs.

What a diagnostic holds today: its code (`Id`), its severity (`Level`) and one integer location
(`Offset`). Depending on the code, the location is:
- a byte offset in the file (syntax, cross-reference and stream codes);
- an offset in the decoded content stream (content operators);
- an object number or entry position (`Object_Missing`, `Page_Tree_Invalid`, `Page_Count_Mismatch`,
  `Page_Box_Invalid`, `Resource_Missing`, and the annotation `Active_Content_Present` /
  `Attachment_Present`);
- `No_Value`.

The record's other location fields (`Object_Number`, `Generation`, `Page`, `Operator`, `Argument_Count`,
`Arguments`) exist in the API but are not filled yet; they keep their defaults. Six codes are reserved and
never emitted: `Invalid_Call_State`, `Source_Short_Read`, `Source_Length_Changed`,
`Colour_Approximated`, `Transparency_Unsupported`, `Signature_Present`. The `Pdflib.Diagnostics`
specification describes when each code is emitted.

Quality flags: Active_Content_Ignored,
Font_Substituted, Unmapped_Text, Approximate_Colour, Unsupported_Visible_Content,
Unavailable_Static_Appearance, Heuristic_Reading_Order, ICC_Profile_Not_Applied.

## Classification

One rule decides between the failure statuses; "P15-02 directed" asserts the exact status and
diagnostic of each case below, and the fuzz harness checks that every failure carries an error
diagnostic and that Success never does.

| Cause | Status | Examples (diagnostic) |
|---|---|---|
| The bytes break ISO 32000 | Invalid_Document | xref or page-tree cycle (`xref_cycle`, `page_tree_invalid`), form recursion (`object_cycle`), number overflow (`number_out_of_range`), short image data (`image_invalid`), corrupt JPEG (`filter_data_corrupt`), a malformed glyph program in a Strict build (`font_invalid`), an operator outside its context (`operator_context_invalid`; a page-level `n` is only a warning, SPECIFICATION D11) |
| Valid PDF that pdflib does not implement | Unsupported_Feature | JPX (`filter_unsupported`), unknown filter (`filter_unknown`), Separation/DeviceN (`colour_space_unsupported`), drawing Type3 glyphs (`font_unsupported`), Type 4 functions (`function_invalid`) |
| A configured limit, however valid the document | Resource_Limit_Exceeded | decompression bomb, nesting, graphics-state depth, operator count, image dimensions, a finite page box or coordinate beyond `Page_Coordinate_Magnitude` (`limit_exceeded`) |
| The caller's token or deadline | Cancelled | `operation_cancelled` |
| /Encrypt in the effective trailer | Encrypted_Document | `encryption_present` |

Changed in phase 15: a finite page box value (or a box scaled by UserUnit) beyond
`Page_Coordinate_Magnitude` is Resource_Limit_Exceeded, as the limit is configurable (a non-finite value
stays Invalid_Document); a glyph whose program is malformed is Invalid_Document in a Strict build
(Best_Effort omits the glyph with Incomplete_Rendering, as before); an explicit destination that cannot
be read inside an outline is an invalid destination with a warning, not a failed outline.
