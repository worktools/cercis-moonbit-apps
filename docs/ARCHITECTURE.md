# Architecture Guide (`cercis-moonbit-apps`)

> [!NOTE]
> **Experimental Status**: `cercis-moonbit-apps` is an experimental MoonBit 1.0 ecosystem translation created for multi-target (`native` / `js` / `wasm`) validation and container testing. The active production platform in real use is [`worktools/cercis-apps`](https://github.com/worktools/cercis-apps).

`cercis-moonbit-apps` is an end-to-end pure-MoonBit 1.0 snapshot PaaS where **every revision bundles frontend static assets, a WASI backend module, and an isolated Copy-on-Write SQLite database branch**.

```mermaid
flowchart LR
  Dev["Developer / AI Agent<br/>cercis CLI (native)"] -->|"Deploy / Promote / Doctor"| Caddy["Caddy Reverse Proxy<br/>On-Demand Wildcard TLS"]
  Browser["End User / Console<br/>respo.mbt (js)"] --> Caddy
  Caddy -->|"Host: cercis.example.com"| CP["Control Plane (/api/v1/*)<br/>MoonBit Async HTTP Server"]
  Caddy -->|"Host: notes.apps.example.com"| Prod["Active Production Router<br/>notes_prod.db + WASI"]
  Caddy -->|"Host: rev3--notes.apps.example.com"| Prev["Preview Revision Router<br/>CoW notes_r3.db + WASI"]
  CP --> Meta[("platform_meta.db<br/>SQLite WAL")]
  Prod --> Wasm["Wasmtime Sandbox<br/>MoonBit / Rust / Calcit WASI"]
  Prev --> Wasm
```

## 1. Multi-Target MoonBit Stack

| Layer | MoonBit Target | Package / Module | Key Dependencies |
| --- | --- | --- | --- |
| Domain & Crypto | `native` (portable) | `core` | `cc06b/mooncry` (SHA-256, HMAC, PBKDF2, ChaCha20-Poly1305) |
| SQLite CoW Storage | `native` | `storage` | `daqing/sqlite` (`libsqlite3` C FFI) |
| WASI Sandbox Runner | `native` | `runtime` | `moonbitlang/core/async/process` + `wasmtime` |
| Unified HTTP Server | `native` | `server`, `cmd/cercis_server` | `moonbitlang/core/async/http` |
| Developer CLI | `native` | `cmd/cercis` | `moonbitlang/core/async/http`, `core` |
| Web Console SPA | `js` | `web/` | `tiye/respo`, `tiye/respo_css`, `tiye/dom-ffi` |
| Tenant App Backend | `wasm` (WASI) | `examples/moonbit-fullstack-notes/backend` | `moonbitlang/core/env` |

## 2. Scale-to-Zero SQLite + Copy-on-Write (`CoW`) Revision Branching

Traditional per-app database servers keep idle memory allocated even when an internal tool receives zero traffic. By storing each application's relational state in a dedicated SQLite WAL file:

1. **Zero idle RAM**: An idle app consumes **0 bytes of database process memory**—only disk blocks.
2. **Instant CoW preview branches**: Deploying revision `rN` clones `<slug>_prod.db` into `<slug>_rN.db`:
   - If the WAL file is clean/empty, `AppDbManager::fork_db_cow` attempts OS-level Copy-on-Write (`cp -c` `clonefile(2)` on macOS APFS, `cp --reflink=auto` `FICLONE` on Linux XFS/Btrfs), sharing unchanged 4 KiB blocks at near-zero disk cost.
   - If WAL frames are active or the filesystem does not support reflinks, it transparently executes SQLite `VACUUM INTO '<slug>_rN.db'` for a transactionally consistent snapshot.
3. **Safe schema evolution**: Migrations run first on `<slug>_rN.db`. Destructive DDL (`DROP TABLE`, `DROP COLUMN`, `TRUNCATE`) is blocked unless `allow_destructive` is explicitly enabled. Promoting `rN` automatically creates a `pre_promote_rN` CoW snapshot before applying pending migrations to `<slug>_prod.db`.

## 3. Isolated Per-App End-User Authentication (`/_cercis/auth/*`)

Platform administrator credentials (`platform_meta.db`) are **strictly isolated** from tenant application users:

- Enabling `"mode": "cercis_users"` in `cercis.json` provisions `_cercis_auth_users` and `_cercis_auth_sessions` inside that app's own SQLite database (`<slug>_prod.db` and its CoW branches).
- App tokens use the `cercis_u_` prefix and are hashed with a domain-separated HMAC key (`HMAC-SHA256(token_key, "app:<app_id>:" + token)`), so a token from app A can never authenticate against app B or the platform control plane.
- Every app automatically exposes:
  - `GET /_cercis/auth/ui` — zero-dependency hosted Sign-In / Sign-Up / Account Center HTML page.
  - `POST /_cercis/auth/register`, `POST /_cercis/auth/login`, `GET /_cercis/auth/me`, `POST /_cercis/auth/logout`, `POST /_cercis/auth/change-password`.

## 4. Tenant WASI Contract & Scheduled Tasks

For API requests matching `api_prefix` (default `/api`) or scheduled cron triggers (`/_cercis/cron/<name>`):

- **Inputs**:
  - `stdin`: raw HTTP request body.
  - Preopened `/data/app.db`: isolated SQLite database for the target production or preview revision.
  - Environment variables: `CERCIS_METHOD`, `CERCIS_PATH`, `CERCIS_APP_SLUG`, `CERCIS_REVISION`, `CERCIS_ENV` (`production` | `preview`), `CERCIS_DB_PATH`, `CERCIS_REQUEST_ID`, and authenticated user claims (`CERCIS_USER_ID`, `CERCIS_USER_NAME`, `CERCIS_USER_ROLE`) or `CERCIS_CRON_NAME`.
- **Output (`stdout`)**:
  ```json
  {
    "status": 200,
    "content_type": "application/json; charset=utf-8",
    "headers": {},
    "body": { "ok": true }
  }
  ```
- Note: External HTTP requests to `/_cercis/cron/*` are rejected with `403 Forbidden`; only the internal scheduler and authenticated `POST /api/v1/apps/{slug}/schedules/{name}/run` (`cercis cron-run`) can invoke cron handlers.
