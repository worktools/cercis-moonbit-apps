<p align="center"><img src="./docs/assets/logo.svg" alt="Cercis MoonBit logo" width="120" /></p>

# Cercis MoonBit Apps (`cercis-moonbit-apps`)

[English](./README.md) | [简体中文](./README.zh-CN.md)

[![CI](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/ci.yml/badge.svg)](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/ci.yml)
[![Docker Image](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/docker.yml/badge.svg)](https://github.com/worktools/cercis-moonbit-apps/actions/workflows/docker.yml)
[![MoonBit 1.0](https://img.shields.io/badge/MoonBit-1.0-7c3aed)](https://www.moonbitlang.com/)
[![Status](https://img.shields.io/badge/Status-Experimental-f59e0b)](#status--production-counterpart)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](./LICENSE)

> [!IMPORTANT]
> **Experimental Project Notice**: `cercis-moonbit-apps` is an **experimental** MoonBit 1.0 ecosystem translation and architectural exploration. It is **not** the primary production deployment—the actively used and maintained production platform is **[`worktools/cercis-apps`](https://github.com/worktools/cercis-apps)** (Rust + Calcit + UnionID + Respo). This repository exists to validate end-to-end MoonBit (`native` + `js` + `wasm`) capabilities and ships a standalone runnable Docker image (`ghcr.io/worktools/cercis-moonbit-apps`) for testing and evaluation.

**Cercis MoonBit Apps** is an end-to-end **MoonBit 1.0** full-stack snapshot PaaS across all three MoonBit compilation targets (`native`, `js`, and `wasm`).

Every deployed revision bundles **static frontend assets + a sandboxed WASI backend + an isolated Copy-on-Write (`CoW`) SQLite database branch** so teams and AI agents can iterate rapidly on `rev<seq>--<app>.<domain>` preview URLs and promote verified snapshots to `<app>.<domain>` with zero idle database memory overhead.

---

## Highlights

- **100% Multi-Target MoonBit 1.0 Stack**:
  - **`native` (`cmd/cercis_server`, `cmd/cercis`)**: Single-port async HTTP control plane + wildcard tenant data plane (`moonbitlang/core/async/http`) and 22-command developer CLI.
  - **`js` (`web/`)**: Interactive reactive Web Console built with [`tiye/respo`](https://mooncakes.io/docs/tiye/respo), [`tiye/respo_css`](https://mooncakes.io/docs/tiye/respo_css), and [`tiye/dom-ffi`](https://mooncakes.io/docs/tiye/dom-ffi).
  - **`wasm` (`examples/moonbit-fullstack-notes/backend/`)**: Tenant WASI HTTP & scheduled cron handlers compiled directly with `moon build --target wasm --release` and executed in sandboxed `wasmtime`.
- **Scale-to-Zero Per-App SQLite + Copy-on-Write (`CoW`) Branching**:
  - Powered by [`daqing/sqlite`](https://mooncakes.io/docs/daqing/sqlite). Idle apps consume **0 bytes of database RAM**.
  - Preview revisions fork `<slug>_prod.db` -> `<slug>_r<seq>.db` via OS-level CoW (`cp -c` APFS / `cp --reflink=auto` XFS & Btrfs) with transactional SQLite `VACUUM INTO` fallback when WAL frames are active.
  - Non-destructive SQL migration guard blocks `DROP TABLE` / `DROP COLUMN` / `TRUNCATE` unless explicitly authorized, and `promote` takes an automatic `pre_promote_r<seq>` CoW backup first.
- **Isolated Per-App End-User Authentication (`/_cercis/auth/*`)**:
  - Opt-in `"mode": "cercis_users"` provisions `_cercis_auth_users` & `_cercis_auth_sessions` inside each app's own SQLite DB—completely isolated from platform admins—plus a zero-dependency hosted Sign-In / Account Center UI at `/_cercis/auth/ui`.
- **CLI Browser Device Login, Cron Scheduler & 7-Point `cercis doctor`**:
  - RFC 8628-style browser device login (`cercis login`), declarative WASI cron schedules (`cercis cron-list`, `cercis cron-run`), SQL inspection (`cercis db-tables`, `cercis db-query`), CoW snapshot restore, and `cercis doctor <slug>`.

---

## Project Structure

```text
cercis-moonbit-apps/
├── moon.mod                      # Root native MoonBit module (worktools/cercis_moonbit_apps)
├── core/                         # Domain types, `suberror CercisError`, wildcard routing, manifest & crypto
├── storage/                      # SQLite WAL metadata, CoW DB branch manager, app auth & SHA-256 blob store
├── runtime/                      # Sandboxed Wasmtime WASI runner with timeout & JSON HTTP envelope
├── server/                       # Unified Control Plane (/api/v1/*) + Wildcard Tenant HTTP Server + Cron
├── cmd/
│   ├── cercis_server/            # Native `cercis-server` executable
│   └── cercis/                   # Native `cercis` CLI executable (22 subcommands)
├── web/                          # JS target Web Console (`tiye/respo` + `tiye/respo_css` + `tiye/dom-ffi`)
├── examples/
│   └── moonbit-fullstack-notes/  # Full-stack MoonBit WASI (`--target wasm`) example application
├── deploy/
│   ├── Caddyfile                 # Caddy reverse proxy with On-Demand Wildcard TLS (`/api/v1/tls-ask`)
│   ├── docker-compose.yml        # Single-container Docker Compose quick start
│   ├── .env.example              # Environment template for Docker Compose
│   └── k8s/cercis-moonbit-apps.yaml # Kubernetes / k3s StatefulSet + PVC + Service
├── docs/
│   ├── ARCHITECTURE.md           # Deep dive: SQLite CoW, WASI contract, per-app auth
│   └── DEPLOYMENT.md             # Docker, Wildcard DNS, k3s & Caddy production guide
└── Dockerfile                    # Multi-stage Debian build (MoonBit native + JS + Wasmtime)
```

### MoonBit Ecosystem Packages Used

| Package | Target | Role |
| --- | --- | --- |
| `moonbitlang/core` + `moonbitlang/async` | `native`, `js`, `wasm` | Standard library, JSON literals, async HTTP server/client, process & FS |
| [`daqing/sqlite`](https://mooncakes.io/docs/daqing/sqlite) | `native` | SQLite3 WAL persistence, prepared statements & `VACUUM INTO` |
| [`cc06b/mooncry`](https://mooncakes.io/docs/cc06b/mooncry) | `native` | Pure-MoonBit SHA-256, HMAC-SHA256, PBKDF2, ChaCha20-Poly1305, Base64/Hex |
| [`tiye/respo`](https://mooncakes.io/docs/tiye/respo), [`tiye/respo_css`](https://mooncakes.io/docs/tiye/respo_css), [`tiye/dom-ffi`](https://mooncakes.io/docs/tiye/dom-ffi) | `js` | Functional virtual-DOM & typed CSS-in-MoonBit Web Console |

---

## Quick Start

### Prerequisites

- [MoonBit 1.0 toolchain](https://www.moonbitlang.com/download/) (`moon` / `moonc v1.0.0+`)
- System `libsqlite3` (`brew install sqlite` on macOS, `apt-get install libsqlite3-dev` on Ubuntu/Debian)
- [`wasmtime`](https://wasmtime.dev/) CLI in `PATH` (for executing tenant WASI backends)

### 1. Run Tests & Build All Three Targets

```bash
# Run native unit, literate README.mbt.md & end-to-end HTTP integration tests (zero warnings)
moon update
moon test --target native --deny-warn

# Build native server & CLI binaries
moon build --target native --release cmd/cercis_server
moon build --target native --release cmd/cercis

# Build respo.mbt Web Console (JS target)
(cd web && moon update && moon check --target js --deny-warn && moon build --target js --release)

# Build example MoonBit WASI backend (Wasm target)
(cd examples/moonbit-fullstack-notes/backend && moon check --target wasm --deny-warn && moon build --target wasm --release)
```

### 2. Start `cercis-server` Locally

```bash
export CERCIS_MASTER_KEY="$(openssl rand -hex 32)"
./_build/native/release/build/cmd/cercis_server/cercis_server.exe \
  --listen 127.0.0.1:7900 \
  --base-domain apps.localhost \
  --console-hosts cercis.localhost,localhost,127.0.0.1 \
  --data-dir ./data \
  --web-dist ./web
```

Open `http://localhost:7900` to bootstrap the initial Admin account in the `respo.mbt` Web Console (or via `cercis register`).

### 3. Deploy & Promote a MoonBit Full-Stack Snapshot via CLI

```bash
alias cercis="./_build/native/release/build/cmd/cercis/cercis.exe"

# Authenticate via browser device flow (or `cercis register http://127.0.0.1:7900 admin secret1234`)
cercis login http://127.0.0.1:7900

# Deploy the MoonBit WASI example as a CoW preview revision and promote to production
cercis deploy \
  --dir examples/moonbit-fullstack-notes \
  --create-if-missing \
  --promote \
  --summary "Initial MoonBit WASI snapshot"

# Run 7-point automated health & database diagnostics
cercis doctor notes
```

---

## CLI Reference (`cercis`)

| Category | Command | Description |
| --- | --- | --- |
| **Auth** | `cercis login [endpoint]` | Browser device-code authorization (`~/.config/cercis-moonbit/credentials.json`) |
| | `cercis register <endpoint> <user> <pass>` | Bootstrap initial admin account and save credentials |
| | `cercis whoami` / `cercis logout` | Inspect current session or clear local credentials |
| **Project & Deploy** | `cercis init <slug> [--dir <path>]` | Scaffold a full-stack MoonBit WASI + SQLite project (`cercis.json`) |
| | `cercis apps` / `cercis revisions <slug>` | List applications or all active/preview revisions |
| | `cercis deploy [--dir <path>] [--promote]` | Run local build/tests, fork CoW SQLite DB, migrate & publish revision |
| | `cercis promote <slug> <rev>` | Snapshot `prod.db` and switch live `<slug>.<domain>` traffic to `r<rev>` |
| | `cercis rollback <slug>` | Roll back to the most recently archived production revision |
| | `cercis prune <slug> [--keep 5]` | Garbage-collect old unpinned preview revisions and CoW DB files |
| **SQLite CoW DB** | `cercis db-tables <slug> [--revision N]` | List SQLite tables & row counts for production or preview branch |
| | `cercis db-query <slug> "<sql>" [--write]` | Execute read-only (or `--write`) SQL against production or preview DB |
| | `cercis db-snapshots <slug>` | List CoW SQLite backups |
| | `cercis db-snapshot-create <slug> [label]` | Take an instant CoW backup of `<slug>_prod.db` |
| | `cercis db-restore <slug> <snapshot>` | Safety-snapshot current DB and restore from `<snapshot>` |
| **Cron & Ops** | `cercis cron-list <slug>` | List configured WASI scheduled tasks |
| | `cercis cron-run <slug> <name>` | Trigger a scheduled WASI job on demand (`POST /_cercis/cron/<name>`) |
| | `cercis logs <slug>` / `cercis errors <slug>` | View WASI invocation latency logs or structured error telemetry |
| | `cercis doctor <slug>` | Run 7-point automated diagnosis across revisions, SQLite, WASI & auth |
| | `cercis docs` | Print platform endpoints and WASI environment contract |

---

## `cercis.json` Application Manifest

```json
{
  "app": {
    "slug": "notes",
    "name": "MoonBit Full-Stack Notes",
    "api_prefix": "/api/"
  },
  "build": {
    "frontend_dir": "dist",
    "wasm_cmd": "cd backend && moon build --target wasm --release",
    "wasm_file": "backend/_build/wasm/release/build/moonbit_fullstack_notes_api.wasm",
    "migrations_dir": "migrations"
  },
  "test": {
    "health_path": "/api/health",
    "expect_status": 200
  },
  "auth": {
    "mode": "cercis_users",
    "allow_signup": true,
    "protect_api": "optional"
  },
  "schedules": [
    {
      "name": "hourly-cleanup",
      "every": "1h",
      "path": "/_cercis/cron/hourly-cleanup",
      "method": "POST"
    }
  ]
}
```

---

## Docker & Kubernetes Deployment

```bash
# Quick start with Docker Compose (pulls ghcr.io/worktools/cercis-moonbit-apps:latest)
cp deploy/.env.example deploy/.env
# Set CERCIS_MASTER_KEY in deploy/.env (e.g. openssl rand -hex 32)
docker compose -f deploy/docker-compose.yml --env-file deploy/.env up -d
```

For single `docker run`, wildcard DNS (`*.apps.example.com`), Caddy On-Demand TLS (`/api/v1/tls-ask`), and Kubernetes / k3s manifests (`deploy/k8s/cercis-moonbit-apps.yaml`), see:

- [Architecture Guide (`docs/ARCHITECTURE.md`)](./docs/ARCHITECTURE.md)
- [Deployment Guide (`docs/DEPLOYMENT.md`)](./docs/DEPLOYMENT.md)
- [Contributor & Agent Conventions (`AGENTS.md`)](./AGENTS.md)

## License

MIT. See [LICENSE](./LICENSE).
