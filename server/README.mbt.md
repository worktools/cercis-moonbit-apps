# `server` — Unified Control Plane & Wildcard Tenant HTTP Server

`worktools/cercis_moonbit_apps/server` implements the single-port async HTTP server (`moonbitlang/core/async/http`) and background cron scheduler:

- **Host-header routing**:
  - Console host (`cercis.<domain>` / `localhost:7900`) -> `/api/v1/*` Control Plane REST API + `respo.mbt` Web Console static assets + `/api/v1/tls-ask` Caddy On-Demand TLS hook.
  - Active production host (`<slug>.apps.<domain>`) -> tenant static assets, `/_cercis/auth/*` isolated end-user auth & Account Center UI, `/_cercis/telemetry/error`, and `/api/*` WASI backend backed by `<slug>_prod.db`.
  - Ephemeral revision preview (`rev<seq>--<slug>.apps.<domain>`) -> isolated revision assets & WASI backend backed by CoW-forked `<slug>_r<seq>.db`.
- **Direct-style error boundary**: Domain handlers `raise @core.CercisError` directly and are converted once into structured `{ "ok": false, "error": { "code", "message" } }` HTTP responses at `handle_request`.
