# `runtime` — Sandboxed Tenant WASI Runner

`worktools/cercis_moonbit_apps/runtime` executes tenant WebAssembly modules (`--target wasm` / WASI) per HTTP request or scheduled cron trigger via `wasmtime`:

- Preopens only the revision's isolated directory so the guest WASI module accesses `/data/app.db` without seeing sibling apps or host filesystem paths.
- Injects standard Cercis environment variables (`CERCIS_APP_SLUG`, `CERCIS_REVISION`, `CERCIS_ENV`, `CERCIS_DB_PATH`, `CERCIS_METHOD`, `CERCIS_PATH`, `CERCIS_REQUEST_ID`, `CERCIS_USER_ID`, `CERCIS_USER_NAME`, `CERCIS_USER_ROLE`, `CERCIS_CRON_NAME`).
- Enforces wall-clock execution timeouts (`@async.with_timeout_opt`) and parses the structured JSON HTTP response envelope (`{ "status": 200, "content_type": "...", "body": ... }`) from stdout while capturing stderr diagnostics.
