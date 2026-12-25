# Third-party assets

Everything under `share/` is third-party data, kept unmodified, with its own license. pdflib's MIT
license does not cover it (implementation plan §1). `check_all` verifies every file against the
SHA-256 values below, and `tools/bin/import_assets --check` verifies that the generated data units in
`src/` match these sources.

## Fonts — `share/fonts/urw-base35`

| Item | Value |
|---|---|
| What | 14 OpenType (CFF) fonts metric-compatible with the PDF standard 14 fonts |
| Upstream | URW++ base35 fonts, https://github.com/ArtifexSoftware/urw-base35-fonts, release 20200910 |
| Obtained from | Debian package `fonts-urw-base35` 20200910-8 (`/usr/share/fonts/opentype/urw-base35`) |
| License | AGPL-3.0 with a font exception (`COPYRIGHT.debian` holds the notice and the AGPL text) |
| Use | **Not compiled into pdflib.** Separate files that a caller may point pdflib's standard-font provider at; the pdflib binary stays MIT. |

| Standard font | File |
|---|---|
| Helvetica, -Bold, -Oblique, -BoldOblique | NimbusSans-Regular, -Bold, -Italic, -BoldItalic |
| Times-Roman, -Bold, -Italic, -BoldItalic | NimbusRoman-Regular, -Bold, -Italic, -BoldItalic |
| Courier, -Bold, -Oblique, -BoldOblique | NimbusMonoPS-Regular, -Bold, -Italic, -BoldItalic |
| Symbol | StandardSymbolsPS |
| ZapfDingbats | D050000L |

## Data compiled into pdflib (through generated units)

| Directory | Content | Upstream | License | Generated unit |
|---|---|---|---|---|
| `share/data/agl` | Adobe Glyph List 2.0 (`glyphlist.txt`) | https://github.com/adobe-type-tools/agl-aglfn (obtained from TeX Live 2024 `fonts/map/glyphlist`) | Apache-2.0 (notice in the file) | `pdflib-internal-glyph_list_data.ads` |
| `share/data/core14-afm` | Adobe AFM files of the 14 PDF core fonts and their `readme.txt` | Adobe Core14 AFMs (1997), obtained from matplotlib v3.9.0 `lib/matplotlib/mpl-data/fonts/pdfcorefonts` | Adobe's permission in `readme.txt` (redistribution allowed with notices kept; modifications noted — the generated unit is marked as derived) | `pdflib-internal-standard_font_data.ads` |
| `share/data/cmap-resources` | 24 predefined CJK CMaps (H and V of UniGB/UniCNS/UniJIS/UniKS -UCS2 and -UTF16, GB-EUC, B5pc, 90ms-RKSJ, KSC-EUC), `LICENSE.md`, `VERSIONS.txt` | https://github.com/adobe-type-tools/cmap-resources (obtained from TeX Live 2024 `fonts/cmap/adobemapping/cmap-resources`); collections Adobe-GB1-5, Adobe-CNS1-7, Adobe-Japan1-7, Adobe-Korea1-2 | BSD-3-Clause (`LICENSE.md`) | `pdflib-internal-predefined_cmap_data.ads` |
| `share/data/mapping-resources-pdf` | The four collection-to-Unicode maps `pdf2unicode/Adobe-GB1-UCS2`, `Adobe-CNS1-UCS2`, `Adobe-Japan1-UCS2`, `Adobe-Korea1-UCS2` (CID to Unicode for text extraction), `LICENSE.txt`, `README.md` | https://github.com/adobe-type-tools/mapping-resources-pdf (obtained from TeX Live 2024 `fonts/cmap/adobemapping/mapping-resources-pdf`) | BSD-3-Clause (`LICENSE.txt`) | `pdflib-internal-predefined_cmap_data.ads` |
| `share/data/unicode` | Unicode Character Database 17.0.0: `UnicodeData.txt`, `CompositionExclusions.txt`, `CaseFolding.txt`, `PropList.txt`; `LICENSE.txt` (https://www.unicode.org/license.txt) | https://www.unicode.org/Public/17.0.0/ucd/ (identical to the pinned copy in the i18n project, `cldr/upstream/ucd`) | Unicode License v3 (`LICENSE.txt`) | `pdflib-internal-unicode_data.ads` |
| `share/data/unicode` (word boundaries) | Unicode Character Database 17.0.0: `auxiliary/WordBreakProperty.txt`, `emoji/emoji-data.txt` (Extended_Pictographic), `LineBreak.txt` and `Scripts.txt` (the Line_Break=SA characters of Thai, Lao, Khmer and Myanmar), with `UnicodeData.txt` (General_Category M) | https://www.unicode.org/Public/17.0.0/ucd/ (downloaded 2026-12-25; the first three are identical to the i18n project's `cldr/upstream/ucd`) | Unicode License v3 (`LICENSE.txt`) | `pdflib-internal-word_break_data.ads` |
| `share/data/icu` | ICU's word lists `thaidict.txt`, `laodict.txt`, `khmerdict.txt`, `burmesedict.txt` (`icu4c/source/data/brkitr/dictionaries/`) and ICU's `LICENSE`, unmodified | https://github.com/unicode-org/icu, tag `release-79.1` (the latest release, 2026-10-22), downloaded from `https://raw.githubusercontent.com/unicode-org/icu/release-79.1/<path>` on 2026-12-25; the lists last changed in 2022 | Unicode License v3 with the third-party notices in `LICENSE` (the Lao and Burmese lists' BSD-style notices are also in their headers) | `pdflib-internal-dictionary_data.ads` |

Each generated unit keeps its data in part packages of at most 1,000 lines, so that no source file exceeds
ada_quality's SRC-06 limit: `pdflib-internal-glyph_list_parts*.ads`, `pdflib-internal-standard_font_parts*.ads`,
`pdflib-internal-predefined_cmap_parts*.ads` and `pdflib-internal-unicode_parts*.ads`. The unit named above joins
them under the names the library uses. `pdflib-internal-word_break_parts*.ads` follow the same scheme.
`pdflib-internal-dictionary_parts-part_*.ads` hold the dictionaries' automaton (293,376 arcs of five characters,
about 1.47 MB of constant strings, 18,000 arcs a part); `pdflib-internal-dictionary_data.ads` does not join
them but refers to each through an access value, so the data is not copied.
`import_assets` writes all of them, deletes part files it no longer writes, and `--check` fails on a
missing, changed or left-over one.

## Checksums (SHA-256)

| File (under `share/`) | SHA-256 |
|---|---|
| `data/agl/glyphlist.txt` | `1d090feeb2cef487186d67f42d0b106bf09abf67e2cd94ab99e238d57c561d56` |
| `data/cmap-resources/Adobe-CNS1-7/CMap/B5pc-H` | `7a2af623d66158fd9b2eae590d3b0373b2e73125f008befda26c40a6c5d396fb` |
| `data/cmap-resources/Adobe-CNS1-7/CMap/B5pc-V` | `f1b09f3752437a802f0992297a18361fd3bceed8e208cfbb97f2e6c035a29d2e` |
| `data/cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UCS2-H` | `fe9c7f1557d58875bc4a16edf377ee0d8c579eaee778135adefbbed1f868c017` |
| `data/cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UCS2-V` | `745fd7a922bedd2d124006a4b5e6a909aaaa9f11eebefbb0477c22a01439a3a8` |
| `data/cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UTF16-H` | `074d175c8c6827184d064f2c48cbe0ba4957bd525fd864184717518acf4db970` |
| `data/cmap-resources/Adobe-CNS1-7/CMap/UniCNS-UTF16-V` | `d21175d1f8a083b606a9a1e17fa98d1cb901a0e833e19d47a6c08fb452c91c11` |
| `data/cmap-resources/Adobe-GB1-5/CMap/GB-EUC-H` | `9c2b268c5fbcc9a23aa76d2f199c97fa9fbfcc0ef43f9f320bb367a6b0a47b20` |
| `data/cmap-resources/Adobe-GB1-5/CMap/GB-EUC-V` | `5acf07ba8e65be8aad1c7a4535574e41cb326abd295e9e5c1eb3e96037260397` |
| `data/cmap-resources/Adobe-GB1-5/CMap/UniGB-UCS2-H` | `d2b100a68c016190347c6e0ecee3e7d6d1accd7395d7e803bf88b7ffef156725` |
| `data/cmap-resources/Adobe-GB1-5/CMap/UniGB-UCS2-V` | `d94d2e56a9a5cb89e0a68c31eba1ff40aa604b3a504be844c67de64af64eec96` |
| `data/cmap-resources/Adobe-GB1-5/CMap/UniGB-UTF16-H` | `4edbe1789ffb0564c14e1b245bbd01eb56bc41326f75d8b041de6847d2ee1d20` |
| `data/cmap-resources/Adobe-GB1-5/CMap/UniGB-UTF16-V` | `7d40dc464b46ad8da9bf4d063dae76b0dc190e29805cbd2826e1599e4b432001` |
| `data/cmap-resources/Adobe-Japan1-7/CMap/90ms-RKSJ-H` | `e0b104bcc8dfb3c2d3e025e12c59182d7e0ee1b5df6f55bc8550d4b3fc83ecd3` |
| `data/cmap-resources/Adobe-Japan1-7/CMap/90ms-RKSJ-V` | `a588f7d20d0c8dbf09693480e62bf3ab80b7453858e4425d4b47650d48e7757b` |
| `data/cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UCS2-H` | `05d064e6b373edf83890e26d7d2a2339482fad265eaf0a2b92ab528af33b5a54` |
| `data/cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UCS2-V` | `b487b2602348ef9c69222fd1a82cd45eea4f756d98e974b94183390c9bd8b6c3` |
| `data/cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UTF16-H` | `8ad46dbc4bd9b62943ad8f0c3c41928a97f0a7f7d36a69bb57bafb0e73e513bc` |
| `data/cmap-resources/Adobe-Japan1-7/CMap/UniJIS-UTF16-V` | `7ccc34d8b1f8279c1e936d6be09baccb20a3e69cdc397d4b7e1d20b5a5493034` |
| `data/cmap-resources/Adobe-Korea1-2/CMap/KSC-EUC-H` | `90e9250027a7a84fc7a2542f91fe61e3a71299214aaa75c617e12a55dfaa0943` |
| `data/cmap-resources/Adobe-Korea1-2/CMap/KSC-EUC-V` | `a51f69ff435ff83b3c200b2043572492be05ac08e98f4662f3938b3f6a1b9a6c` |
| `data/cmap-resources/Adobe-Korea1-2/CMap/UniKS-UCS2-H` | `bb28e3e84154f49c311128a5700cc0187ce4957b10f18dee88089002db7e5501` |
| `data/cmap-resources/Adobe-Korea1-2/CMap/UniKS-UCS2-V` | `76c08c4aace48d92a252e686f9d748ebde009337b59361ec286c4bdc037e5933` |
| `data/cmap-resources/Adobe-Korea1-2/CMap/UniKS-UTF16-H` | `0a1dc38d8dd4e1f55b5a3ab978a2b091109f88f4d08587bbb7864370cda8cfd5` |
| `data/cmap-resources/Adobe-Korea1-2/CMap/UniKS-UTF16-V` | `681aecd86956265504f7875af43eae3985ab263175aa782baa884b0f514f2aa6` |
| `data/cmap-resources/LICENSE.md` | `feb8b068a417681821823ef2e8995072aa111121fa11f8664038f78717f4497c` |
| `data/cmap-resources/VERSIONS.txt` | `eecad50604208c467f04d1177b1ce30b3e60d9ca7b9164d97231b888770b8655` |
| `data/mapping-resources-pdf/LICENSE.txt` | `feb8b068a417681821823ef2e8995072aa111121fa11f8664038f78717f4497c` |
| `data/mapping-resources-pdf/README.md` | `a7672ae741350ce7abcbf0d8efab88db08906cdccd7fcf338c54916209829f8c` |
| `data/mapping-resources-pdf/pdf2unicode/Adobe-CNS1-UCS2` | `57018b0cadcddc537e995894befd93e63c2917b876e382713931eb6809d648fd` |
| `data/mapping-resources-pdf/pdf2unicode/Adobe-GB1-UCS2` | `01ba1aadce97dd9ce49e087aaf2f729e344ee5051f030be888cb5c4fd3827f6c` |
| `data/mapping-resources-pdf/pdf2unicode/Adobe-Japan1-UCS2` | `0fcc0476db4fedb96426f71c64b611c6a88f431428132f1a877492c820a803b7` |
| `data/mapping-resources-pdf/pdf2unicode/Adobe-Korea1-UCS2` | `45bcf869acdcec2507f75836919e589e7137b9f9dbaa8e4975747035024248ef` |
| `data/core14-afm/Courier.afm` | `31d72adad79910126b22a5579ec9e179eee86674ecebe3fcff6f76916193af0e` |
| `data/core14-afm/Courier-Bold.afm` | `b080c323e07cd956770b4988fe61c5213099ecf567dfb00860cbf50ab1d7e2c1` |
| `data/core14-afm/Courier-BoldOblique.afm` | `ce0eb54286c3dd853d5017c25e6be684135a14a9e8fb18fcb18d1bd91a607cbc` |
| `data/core14-afm/Courier-Oblique.afm` | `bd1426e63d6c4d4378862713d4f71567d3fd0d34d41e11337cf5ea514cd56611` |
| `data/core14-afm/Helvetica.afm` | `db772f2830fb6d000907791d8d26a12524d96943a9a739e520ee855c6b25c96f` |
| `data/core14-afm/Helvetica-Bold.afm` | `8b697881c8ee617a177f6f2e2bbc88570b9fd2b9f0e89ecfc0f5507878f988fc` |
| `data/core14-afm/Helvetica-BoldOblique.afm` | `526e4eeaa2b5d435cbb7cba3ff42285a473ce132aa1caddb39b48a52cc10aaf6` |
| `data/core14-afm/Helvetica-Oblique.afm` | `8556038366f9da4aad6d5782ce68afdb96d6d7261da64652f8b5e519110dd91b` |
| `data/core14-afm/readme.txt` | `311bfca694884d86006fb96de443b0f4359635921b95fc6c161bb94d013b7292` |
| `data/core14-afm/Symbol.afm` | `3f951aa17af8cb4aa1e1288c6b9baa8a30d3e990ebdbe8cf9a3d5acabcb9f771` |
| `data/core14-afm/Times-Bold.afm` | `7104e6af62c53f029013fb0641a81e31c98589c8f27b5ea6289b25b092c74321` |
| `data/core14-afm/Times-BoldItalic.afm` | `a7358e772726e91aa87015a001563926ad33dc5a7b2eea9680b34cc78aba385c` |
| `data/core14-afm/Times-Italic.afm` | `6cae69b92329193fd85082f0c89ad7a318df8fb5c939d7efe5343f88ab09473c` |
| `data/core14-afm/Times-Roman.afm` | `86136b527a5acee0c3283d56a6b68fc6a3d60982eb3bb0fb6cc54e83ecc8d77a` |
| `data/core14-afm/ZapfDingbats.afm` | `66e3a6b7d19c2a87e374eabc92a84f86d00884ec242f6ad3253999c408c56a40` |
| `data/icu/burmesedict.txt` | `61d8abc3d9102b2f9bf0c9f44db0d7ab89b18172d8cd26832e4c83174bd8673b` |
| `data/icu/khmerdict.txt` | `87bee2d17cd5148aa36957eb05409eefc124de8ad519b81b789298ef3e60b5d9` |
| `data/icu/laodict.txt` | `3c876934a3fa81031d2333525eafaca6a7c9f842e3b98f18c38880420afb5d36` |
| `data/icu/LICENSE` | `e09827667e0bb3c808b2a463548ba814a5e6249b67353234d70c8dfc2bcc417d` |
| `data/icu/thaidict.txt` | `3166abde40c0f44ab91c28f5ce96d7d1472cb7882e1c0bda0a72f8f69dba4274` |
| `data/unicode/CaseFolding.txt` | `ff8d8fefbf123574205085d6714c36149eb946d717a0c585c27f0f4ef58c4183` |
| `data/unicode/CompositionExclusions.txt` | `2f239196ef3b5b61db5cc476e9bd80f534d15aa1b74e1be1dea5d042a344c85f` |
| `data/unicode/LICENSE.txt` | `e7a93b009565cfce55919a381437ac4db883e9da2126fa28b91d12732bc53d96` |
| `data/unicode/LineBreak.txt` | `e6a18fa91f8f6a6f8e534b1d3f128c21ada45bfe152eb6b1bcc5e15fd8ac92e6` |
| `data/unicode/PropList.txt` | `130dcddcaadaf071008bdfce1e7743e04fdfbc910886f017d9f9ac931d8c64dd` |
| `data/unicode/Scripts.txt` | `9f5e50d3abaee7d6ce09480f325c706f485ae3240912527e651954d2d6b035bf` |
| `data/unicode/UnicodeData.txt` | `2e1efc1dcb59c575eedf5ccae60f95229f706ee6d031835247d843c11d96470c` |
| `data/unicode/WordBreakProperty.txt` | `72274cac1e6b919507db35655c3e175aa27274668a1ece95c28d2069f2ad9852` |
| `data/unicode/emoji-data.txt` | `2cb2bb9455cda83e8481541ecf5b6dfda66a3bb89efa3fa7c5297eccf607b72b` |
| `fonts/urw-base35/COPYRIGHT.debian` | `1315a62758a603a3e6e87a79b8389563789c59c1740b9db8bc2b20e2e2145458` |
| `fonts/urw-base35/D050000L.otf` | `a7bd946b69ae526328f26b5339fb31057dd40950d7b60598f36b2bd06542f105` |
| `fonts/urw-base35/NimbusMonoPS-BoldItalic.otf` | `a67ed9e364c933c79fc3ce88e17a0265334697c184b065407e754d43cbbf6d0a` |
| `fonts/urw-base35/NimbusMonoPS-Bold.otf` | `f036d05d2168c7f71cb11d31e81d11133f3d09711e24ebde19d08a24842384d5` |
| `fonts/urw-base35/NimbusMonoPS-Italic.otf` | `7f1f85498027e07befadd3c7592518909b9e8c7f96ee5615e0b21be0c399c4b4` |
| `fonts/urw-base35/NimbusMonoPS-Regular.otf` | `4f225ca8e13acb16f733ce741693105e527d5f7a5443901b9ecc190fca4e149b` |
| `fonts/urw-base35/NimbusRoman-BoldItalic.otf` | `c84bcb17ab4ee54f16dadad6a3b0b2df37a24f9fc812897c4a59eeca785a5dec` |
| `fonts/urw-base35/NimbusRoman-Bold.otf` | `e0ad81923bc6d85d5426f796217c87963ca1ae3c65e22c87a25b6c6353de299e` |
| `fonts/urw-base35/NimbusRoman-Italic.otf` | `b7c424e6cb79baddfcdcd9a9d87f9fc4fdd06f0e5160066e2b2e47bcd647c7b9` |
| `fonts/urw-base35/NimbusRoman-Regular.otf` | `fd41669443616a7ae890c42e53a58f47fa24a940fd1e367acaff665cf5b6e9d8` |
| `fonts/urw-base35/NimbusSans-BoldItalic.otf` | `3f47fb34fcb7de09f8cbc9f305191340ddebf7a068419f4bb5f49287dea59b87` |
| `fonts/urw-base35/NimbusSans-Bold.otf` | `7f33328e6b4d4cd21b45fa625791928c9407dc702db6780e56b09ca9a3ecaa67` |
| `fonts/urw-base35/NimbusSans-Italic.otf` | `7b0bef5686aa58c0fd0f0d01beeae56664208490e30ca6a25431281c9a0c6402` |
| `fonts/urw-base35/NimbusSans-Regular.otf` | `7c25be4d78155523080ab85b10277150657ff7dabbcad7037bdd536c9b6d0d08` |
| `fonts/urw-base35/StandardSymbolsPS.otf` | `df570efda2df425dbfc004e4e5f77c55ca1b47f8ff28ad60dfad0fccf422b0bd` |
