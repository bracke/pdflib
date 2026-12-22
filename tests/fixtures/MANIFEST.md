# Test fixtures

All fixtures are original to this project (MIT) unless stated otherwise.

## filters/

Frozen reference vectors produced once by an independent LZW encoder written outside the repository
(not by pdflib and not committed), used to test pdflib's LZWDecode against data it did not produce.
The encoder was validated against the worked example of ISO 32000-1 §7.4.4.2 (`-----A---B` →
`80 0B 60 50 22 0C 0C 85 01`), which is also asserted directly in the tests.

| File | Content | SHA-256 |
|---|---|---|
| filters/lzw_early0.bin | LZW of lzw_plain.bin, EarlyChange 0 | 49ca2c139b05b892cbbc2f6d0b0dfa29fd6ff77df00e3a0737993202277ff486 |
| filters/lzw_early1.bin | LZW of lzw_plain.bin, EarlyChange 1 | f1b8b2ed0ecce85672a3c920c05c2f22509bb5adbf96bd088f6514ec64e381d7 |
| filters/lzw_plain.bin | 3000 bytes over a..h, seed 7 | e568d46538f1ca74a37a21e9c846cf220b16dd0a02f2a078be3adfeac62fcd9b |

Small inline vectors in the test sources (zlib/gzip/raw-deflate of a fixed message, ASCII85 of the same
message) were likewise computed once with an independent implementation and are frozen as literals.
