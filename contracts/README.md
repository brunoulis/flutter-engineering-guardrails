# Shared Engineering Guardrails report

Optional `--format guardrails` exports the versioned data contract in `guardrails-report.schema.json`. Existing formats (`text`, `agent`, `json`, `sarif`), defaults, and exit policies remain unchanged. No shared runtime is required.

This schema is vendored identically in the five independent repositories. Canonical source: `cpp-engineering-guardrails/contracts/guardrails-report.schema.json`. Change its version and review all five exports together when changing its semantics.

- `analysisStatus` describes selected analysis coverage, not code quality. `scope.complete` equals whether `analysisStatus` is `COMPLETE`.
- Empty scope, syntax errors (`parse_errors`), skipped files, and incremental `--changed` runs produce explicit `omissions` and report `INCOMPLETE`.
- Checks record actual execution; target runtime tests not executed are recorded as `runtime-tests` with status `UNVERIFIED`.
- Unknown counts/revision are `null`. Measurements without values remain `UNMEASURED` (currently `[]`).
- Findings default to `REVIEW`, never automatically `FIXED`. Original priorities (`P0`–`P3`), confidence (`heuristic`), and evidence basis (`syntax-tree`, `resolved-types`, `import-graph`) are preserved.

Schema SHA-256 for v1: `b496bfa55ad5414d8dcd0446c134afaad176d60919d54557bf50452e9d0b11e1` (LF) / `6f56627818c37fc883ae6d7fa01e7153a546e3895ea66ad993e6f4f5fcde33f8` (CRLF).
