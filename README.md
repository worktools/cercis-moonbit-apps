# cercis-moonbit-apps

[![MoonBit](https://img.shields.io/badge/MoonBit-1.0-purple)](https://www.moonbitlang.com/)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)

A **MoonBit-native** full-stack snapshot app platform (parallel MoonBit edition of [`worktools/cercis-apps`](https://github.com/worktools/cercis-apps)):

- **Native Target (`--target native`)**: Single-binary control plane + wildcard subdomain gateway (`cercis-server`) and CLI (`cercis`) built on `moonbitlang/core/async/http`, `moonbitlang/core/argparse`, [`daqing/sqlite`](https://mooncakes.io/docs/daqing/sqlite), and [`cc06b/mooncry`](https://mooncakes.io/docs/cc06b/mooncry).
- **JavaScript Target (`--target js`)**: Web Console built with [`tiye/respo`](https://mooncakes.io/docs/tiye/respo) (`respo.mbt`) + [`tiye/respo_css`](https://mooncakes.io/docs/tiye/respo_css) + [`tiye/dom-ffi`](https://mooncakes.io/docs/tiye/dom-ffi).
- **WebAssembly Target (`--target wasm`)**: Scale-to-zero WASI tenant backends executed via `wasmtime` with a 15-second hard timeout.
- **SQLite3 CoW Database Branching**: Every app owns an isolated SQLite WAL database (`app_<slug>_prod.db`). Deploying a preview revision `rev<seq>--<slug>` forks the database using OS Copy-on-Write (`cp -c` on APFS / `cp --reflink` on Btrfs/XFS, falling back to file copy), applies checksummed `.sql` migrations with destructive SQL guards, and supports instant CoW snapshots & point-in-time restore.

## Architecture

```
                     ┌──────────────────────────────────────┐
                     │        Caddy (On-Demand TLS)         │
                     │  cercis.<domain> & *.apps.<domain>   │
                     └──────────────────┬───────────────────┘
                                        │ HTTP
                     ┌──────────────────▼───────────────────┐
                     │   cercis-server (MoonBit Native)     │
                     │  • moonbitlang/core/async/http       │
                     │  • Control Plane /api/v1/*           │
                     │  • Per-App Auth /_cercis/auth/*      │
                     │  • Cron Scheduler /_cercis/cron/*    │
                     │  • Telemetry /_cercis/telemetry/error│
                     └─────┬──────────────┬───────────┬─────┘
                           │              │           │
              ┌────────────▼──┐   ┌───────▼────┐   ┌──▼───────────────┐
              │ respo.mbt UI  │   │  Wasmtime  │   │ SQLite3 CoW DBs  │
              │ (MoonBit JS)  │   │ (WASI App) │   │ (daqing/sqlite)  │
              └───────────────┘   └────────────┘   └──────────────────┘
```

## Module Layout

| Path | MoonBit Target | Description |
|------|----------------|-------------|
| `core/` | `native` | Domain models, wildcard host routing (`rev<seq>--<slug>`), `cercis.json` manifest, `mooncry` ChaCha20-Poly1305 & PBKDF2, SQL safety guards |
| `storage/` | `native` | SQLite3 platform metadata (`platform_meta.db`), per-app SQLite CoW branching/snapshots/migrations/auth tables, content-addressed blob store |
| `runtime/` | `native` | WASI `.wasm` runner (`wasmtime`) with 15s timeout, env injection, and JSON HTTP envelope |
| `server/` | `native` | Unified Control Plane + Wildcard Data Plane HTTP server, hosted Account Center UI (`/_cercis/auth/ui`), HTML error pages, background cron scheduler |
| `cmd/server/` | `native` | `cercis-server` executable |
| `cmd/cli/` | `native` | `cercis` CLI executable |
| `web/` | `js` | `respo.mbt` + `tiye/respo_css` Web Console |
| `examples/moonbit-fullstack-notes/` | `wasm` + static | End-to-end MoonBit WASI + SQLite migration example app |
| `deploy/` | K8s / Caddy | Kubernetes StatefulSet & Caddyfile with `/api/v1/tls-ask` on-demand TLS |

## Quickstart

### Prerequisites

- [MoonBit](https://www.moonbitlang.com/download/) (`moon` / `moonc` v1.0+)
- `libsqlite3` (pre-installed on macOS; `apt install libsqlite3-dev` on Debian/Ubuntu)
- [`wasmtime`](https://wasmtime.dev/) (optional locally; bundled in Docker image)

### Build & Test

```bash
# 1. Run all MoonBit native unit & HTTP E2E tests (core, storage, server)
moon test --target native

# 2. Build release native binaries (server + CLI)
moon build --target native --release cmd/server
moon build --target native --release cmd/cli

# 3. Build respo.mbt Web Console (JS target)
cd web && moon build --target js --release

# 4. Build example MoonBit WASI backend (Wasm target)
cd ../examples/moonbit-fullstack-notes/backend && moon build --target wasm --release
```

### Run Locally

```bash
# Start server
./_build/native/release/build/cmd/server/server.exe \
  --listen 127.0.0.1:7900 \
  --base-domain apps.localhost \
  --data-dir ./.cercis-data

# Register first admin user & deploy example app
CERCIS=./_build/native/release/build/cmd/cli/cli.exe
$CERCIS --server http://127.0.0.1:7900 register --username admin --email admin@local --password admin-pass-1234
$CERCIS deploy --dir examples/moonbit-fullstack-notes --create-if-missing --promote
$CERCIS doctor notes
```

### Run with Docker

```bash
docker build -t cercis-moonbit-apps .
docker run --rm -p 7900:7900 \
  -e CERCIS_MASTER_KEY="replace-with-a-strong-random-key" \
  -v cercis-mbt-data:/var/lib/cercis \
  cercis-moonbit-apps
```

## License

Apache-2.0
