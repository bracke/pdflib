# SPARK and proof boundaries

| Unit | Mode | Proof | Assumptions |
|---|---|---|---|
| `Pdflib.Internal.Checked_Arithmetic` | SPARK_Mode On | level 2, all checks and postconditions proved (26 VCs, 0 unproved) | none |

Proof runs through `tools/check_all` (one `gnatprove --mode=prove --level=2 -j2 -u <unit>` per
designated unit, checks as errors). `pdflib_spark.gpr` names the same units and their parent packages
without the dependency crates, for quality tools that prove a whole project (ada_quality's PRF-01
reads `*_spark.gpr`): `gnatprove -P pdflib_spark.gpr --mode=prove --level=2` proves 26 checks, none
unproved. A unit added to the table is added to both. Units are added as phases introduce tractable pure code (lexer
helpers, predictor row arithmetic, sample indexing, bitmap address calculation). Orchestration code with
controlled types, protected objects or upstream calls is not in SPARK; its fault paths are tested.

The legality check (`gnatprove --mode=check --no-subprojects`) covers pdflib's own units only. Since
phase 10 the library imports jpeglib, whose arithmetic-coding units declare SPARK_Mode on types with
access discriminants that GNATprove rejects; dependency crates are checked by their own projects.
