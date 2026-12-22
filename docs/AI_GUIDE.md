# Guide for coding agents

Read `../AGENTS.md` first. Key facts: library is read-only and script-free; all sizes go through
`Internal.Checked_Arithmetic`; every allocation is reserved through `Internal.Budgets`; failures are
`Status` + `Diagnostics`, never swallowed exceptions; tests are `Pdflib.Testing.*` with acceptance IDs in
routine names; run `tools/bin/check_all` before claiming a phase.
