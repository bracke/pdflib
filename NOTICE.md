# Third-party notices

pdflib itself is MIT licensed (`LICENSE`). A binary that links pdflib also contains the data below, compiled
into the library through generated Ada units by `tools/import_assets`. Each source file, its exact license text
and its SHA-256 are in `share/` and `share/ASSETS.md`; distribute this notice and those license files with any
binary that links pdflib.

| Data compiled into the library | Copyright | License (full text) |
|---|---|---|
| Adobe Glyph List 2.0 (glyph name to Unicode) | Copyright 2002, 2010, 2015 Adobe Systems Incorporated | BSD-3-Clause, in the header of `share/data/agl/glyphlist.txt` |
| Predefined CJK CMaps (Adobe-GB1, -CNS1, -Japan1, -Korea1) | Copyright 1990-2019 Adobe | BSD-3-Clause, `share/data/cmap-resources/LICENSE.md` |
| Collection-to-Unicode maps (`pdf2unicode`) | Copyright 1990-2019 Adobe | BSD-3-Clause, `share/data/mapping-resources-pdf/LICENSE.txt` |
| Font metrics of the 14 PDF core fonts (AFM) | Copyright Adobe Systems Incorporated (each AFM file) | Adobe AFM terms, `share/data/core14-afm/readme.txt` (retained unmodified with the AFM files) |
| Unicode Character Database 17.0.0 (decomposition, composition exclusions, case folding, white space) | Copyright 1991-2026 Unicode, Inc. | Unicode License v3, `share/data/unicode/LICENSE.txt` |

Distributed as separate files, **not** part of the library or of any binary that links it:

| Files | Copyright | License |
|---|---|---|
| `share/fonts/urw-base35/*.otf`: the 14 URW base35 substitutes for the PDF standard 14 fonts, read at run time only from a directory the caller names | Copyright 2015 URW Software; 2013, 2014, 2016, 2017 URW++ Design and Development GmbH | AGPL-3.0 with a font exception, `share/fonts/urw-base35/COPYRIGHT.debian` |

Test fixtures carry their own provenance and licenses in `tests/fixtures/MANIFEST.md`; they are not part of a
release of the library.
