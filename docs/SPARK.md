# SPARK and proof boundaries

| Unit | Mode | Proof | Assumptions |
|---|---|---|---|
| `Pdflib.Internal.Checked_Arithmetic` | SPARK_Mode On | level 2, all checks and postconditions proved (26 VCs, 0 unproved) | none |

Proof runs through `tools/check_all` (one `gnatprove --mode=prove --level=2 -j2 -u <unit>` per
designated unit, checks as errors). Units are added as phases introduce tractable pure code (lexer
helpers, predictor row arithmetic, sample indexing, bitmap address calculation). Orchestration code with
controlled types, protected objects or upstream calls is not in SPARK; its fault paths are tested.
