# AGENTS.md — MoonBit 1.0 Development Guide for `cercis-moonbit-apps`

This repository is a multi-target **MoonBit 1.0** (`moonc v1.0.0+`) full-stack snapshot PaaS implementation across `native`, `js`, and `wasm`.

## Module & Package Layout

- **Root module (`worktools/cercis_moonbit_apps`, target `native`)** — `moon.mod`
  - `core/`: Domain types, `pub(all) suberror CercisError`, wildcard host routing, `cercis.json` manifest parser, and pure-MoonBit crypto (`cc06b/mooncry`).
  - `storage/`: SQLite WAL platform metadata store, per-app SQLite CoW branch manager (`cp -c` APFS / `cp --reflink=auto` XFS/Btrfs + `VACUUM INTO` fallback), per-app isolated `_cercis_auth_*` tables, and content-addressed blob store (`daqing/sqlite`).
  - `runtime/`: Sandboxed WASI execution runner invoking `wasmtime` with per-invocation timeout and JSON HTTP response envelope parsing.
  - `server/`: Unified single-port Control Plane + Wildcard Subdomain Data Plane async HTTP server (`moonbitlang/core/async/http`) and background cron scheduler.
  - `cmd/cercis_server/`: Native server executable (`cercis_server.exe`).
  - `cmd/cercis/`: Native developer CLI executable (`cercis.exe`) with 22 commands.
- **Web Console module (`web/`, `worktools/cercis_moonbit_web`, target `js`)** — `web/moon.mod`
  - Built with `tiye/respo`, `tiye/respo_css`, and `tiye/dom-ffi`.
- **Example WASI tenant module (`examples/moonbit-fullstack-notes/backend/`, target `wasm`)** — `examples/moonbit-fullstack-notes/backend/moon.mod`

## Idiomatic MoonBit 1.0 Rules

1. **Modern manifest files**: Always use `moon.mod` and `moon.pkg` (not legacy `moon.mod.json` / `moon.pkg.json`).
2. **Top-level block separators**: Separate top-level declarations and doc comments with `///|`.
3. **Checked exceptions (`suberror` + `raise`)**:
   - Domain errors are modeled via `pub(all) suberror CercisError` in `core/types.mbt`.
   - Failable functions use direct-style `-> T raise CercisError` rather than `Result[T, CercisError]` (which triggers MoonBit warning `[0078] result_error_return`).
   - Catch errors with `try { ... } catch { err => ... }` (legacy `try?` is removed in MoonBit 1.0).
4. **JSON literal sugar**: Construct `Json` payloads directly with typed literals (`({ "ok": true, "count": 1 } : Json)`) instead of verbose `Json::object(Map([...]))` chains.
5. **Zero warnings (`--deny-warn`)**: Every package across all 3 targets must pass `moon check --deny-warn` and `moon test --deny-warn` with zero warnings.
6. **Generated `.mbti` interfaces & formatting**: Before committing public API changes, run `moon info && moon fmt` and review diffs in `pkg.generated.mbti`.

## Verification Commands

```bash
# 1. Native library tests (including README.mbt.md literate checks) + server & CLI builds
moon test --target native --deny-warn
moon build --target native --release cmd/cercis_server
moon build --target native --release cmd/cercis

# 2. Respo.mbt Web Console (JS target)
(cd web && moon check --target js --deny-warn && moon build --target js --release)

# 3. Example tenant WASI backend (Wasm target)
(cd examples/moonbit-fullstack-notes/backend && moon check --target wasm --deny-warn && moon build --target wasm --release)

# 4. Regenerate .mbti public interfaces & format all MoonBit sources
moon info && moon fmt
(cd web && moon fmt)
(cd examples/moonbit-fullstack-notes/backend && moon fmt)
```
