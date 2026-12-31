# Deployment Guide — Quick Tryout, Docker Compose, Kubernetes (k3s) & Caddy TLS

> **Note**: `cercis-moonbit-apps` is the experimental MoonBit 1.0 edition of Cercis. For the actively maintained production platform (Rust + Calcit + UnionID + COS/CDN), see [`worktools/cercis-apps`](https://github.com/worktools/cercis-apps).

`cercis-moonbit-apps` packages the native MoonBit server (`cercis-server`), CLI (`cercis`), `respo.mbt` Web Console (`/opt/cercis/web-dist`), embedded SQLite3, and `wasmtime` into a single lightweight Debian container image (`ghcr.io/worktools/cercis-moonbit-apps:latest`).

---

## 1. 5-Minute Local Tryout (Docker Compose or `docker run`)

### Option A: Docker Compose (Recommended)

```bash
git clone https://github.com/worktools/cercis-moonbit-apps.git
cd cercis-moonbit-apps

cp deploy/.env.example deploy/.env
python3 - <<'PY'
import secrets, pathlib
p = pathlib.Path("deploy/.env")
p.write_text(p.read_text().replace("replace-with-64-hex-chars-master-key", secrets.token_hex(32)))
PY

docker compose -f deploy/docker-compose.yml --env-file deploy/.env up -d
```

### Option B: Single `docker run`

```bash
docker run -d \
  --name cercis-moonbit \
  -p 7900:7900 \
  -e CERCIS_MASTER_KEY="$(openssl rand -hex 32)" \
  -v "$(pwd)/deploy/cercis-data:/var/lib/cercis" \
  ghcr.io/worktools/cercis-moonbit-apps:latest \
  --listen=0.0.0.0:7900 \
  --base-domain=apps.localhost \
  --console-hosts=cercis.localhost,localhost,127.0.0.1 \
  --public-scheme=http \
  --data-dir=/var/lib/cercis \
  --web-dist=/opt/cercis/web-dist
```

### Verify & Bootstrap First Admin

```bash
curl -s http://127.0.0.1:7900/api/v1/health
```

1. Open `http://localhost:7900` in your browser and register the **first account** (automatically promoted to platform `Admin`).
2. Or bootstrap via the CLI bundled inside the container (or compiled locally with `moon build --target native --release cmd/cercis`):

```bash
# Using the locally compiled CLI:
alias cercis="./_build/native/release/build/cmd/cercis/cercis.exe"
cercis login http://localhost:7900

# Deploy & promote the bundled MoonBit WASI full-stack example:
cercis deploy \
  --dir examples/moonbit-fullstack-notes \
  --create-if-missing \
  --promote \
  --summary "Initial MoonBit WASI snapshot"

# Run 7-point automated diagnostics:
cercis doctor notes
```

Modern browsers resolve `*.localhost` to `127.0.0.1` automatically, so you can open `http://notes.apps.localhost:7900` and preview revisions like `http://rev1--notes.apps.localhost:7900` directly without editing `/etc/hosts`.

---

## 2. Wildcard DNS & Filesystem Preparation (Production)

### DNS Records

Point three DNS records to your server's public IP:

| Record | Type | Target | Purpose |
| --- | --- | --- | --- |
| `cercis.example.com` | `A` / `AAAA` | `<server-ip>` | Web Console & `/api/v1/*` Control Plane |
| `apps.example.com` | `A` / `AAAA` | `<server-ip>` | Alternate Console & Base Apps Domain |
| `*.apps.example.com` | `A` / `AAAA` | `<server-ip>` | Active apps (`notes.apps.example.com`) & previews (`rev2--notes.apps.example.com`) |

Preview revisions use the single-level `rev<seq>--<slug>.apps.example.com` naming convention so a single `*.apps.example.com` wildcard certificate (or Caddy On-Demand TLS via `/api/v1/tls-ask`) covers every preview revision without nested subdomain TLS issues.

### Copy-on-Write (`CoW`) Filesystem

- **Linux (Recommended)**: Mount `/var/lib/cercis` on **XFS** (`mkfs.xfs -m reflink=1`) or **Btrfs** so `cp --reflink=auto` performs instant O(1) Copy-on-Write SQLite database forks.
- **macOS (APFS)**: Native `cp -c` CoW cloning works out of the box.
- **ext4 / Fallback**: Automatically falls back to transactional SQLite `VACUUM INTO` / copy with identical behavior.

---

## 3. Production Deployment

### Option A: Docker Compose + Host Caddy

1. Update `deploy/.env`:
   ```dotenv
   CERCIS_DATA_DIR=/var/lib/cercis
   CERCIS_BASE_DOMAIN=apps.example.com
   CERCIS_CONSOLE_HOSTS=cercis.example.com,apps.example.com
   CERCIS_PUBLIC_SCHEME=https
   ```
2. Start the container:
   ```bash
   docker compose -f deploy/docker-compose.yml --env-file deploy/.env up -d
   ```
3. Configure Caddy on the host using [`deploy/Caddyfile`](../deploy/Caddyfile) (replace `cercis-moonbit-apps:7900` with `127.0.0.1:7900` and `example.com` with your domain). Caddy checks `GET /api/v1/tls-ask` before issuing any On-Demand TLS certificate, preventing certificate abuse on unknown hostnames.

### Option B: Kubernetes / k3s + Caddy

1. Update `apps.example.com` and `cercis.example.com` in [`deploy/k8s/cercis-moonbit-apps.yaml`](../deploy/k8s/cercis-moonbit-apps.yaml).
2. Create the namespace and master-key secret, then apply the StatefulSet:
   ```bash
   kubectl create namespace cercis-moonbit-apps --dry-run=client -o yaml | kubectl apply -f -
   kubectl -n cercis-moonbit-apps create secret generic cercis-moonbit-secrets \
     --from-literal=CERCIS_MASTER_KEY="$(openssl rand -hex 32)"
   kubectl apply -f deploy/k8s/cercis-moonbit-apps.yaml
   kubectl -n cercis-moonbit-apps rollout status statefulset/cercis-moonbit-apps
   ```
3. Point Caddy ([`deploy/Caddyfile`](../deploy/Caddyfile)) at `cercis-moonbit-apps.cercis-moonbit-apps.svc.cluster.local:7900` (or expose via NodePort / Ingress).

---

## 4. Environment Variables & CLI Flags Reference

| Variable | CLI Flag | Default | Description |
| --- | --- | --- | --- |
| `CERCIS_MASTER_KEY` | — | *(dev fallback)* | Master secret (>= 16 chars) for PBKDF2 derivation of ChaCha20-Poly1305 secret encryption & HMAC token keys |
| `CERCIS_LISTEN` | `--listen` | `127.0.0.1:7900` | Bind address (`0.0.0.0:7900` in Docker/K8s) |
| `CERCIS_BASE_DOMAIN` | `--base-domain` | `apps.localhost` | Base wildcard domain for tenant apps |
| `CERCIS_CONSOLE_HOSTS` | `--console-hosts` | `cercis.localhost,localhost,127.0.0.1` | Comma-separated control-plane hostnames |
| `CERCIS_PUBLIC_SCHEME` | `--public-scheme` | `http` | `https` when behind Caddy TLS |
| `CERCIS_DATA_DIR` | `--data-dir` | `./data` | Persistent storage root (`platform_meta.db`, `dbs/`, `blobs/`) |
| `CERCIS_WEB_DIST` | `--web-dist` | *(optional)* | Directory containing compiled `respo.mbt` Web Console assets |
| `CERCIS_ALLOW_OPEN_REGISTRATION` | — | `false` | When `false`, only the first user can self-register (bootstrapping Admin) |

---

## 5. Backups & Troubleshooting

- **Backups**: Take instant per-app CoW SQLite snapshots with `cercis db-snapshot-create <slug> daily` or archive `/var/lib/cercis` periodically.
- **App hostname falls back to Console / 404**: Verify your reverse proxy preserves the incoming `Host` header (`header_up Host {http.request.host}`) and `--base-domain` matches your DNS zone.
- **WASI invocation errors**: Run `cercis doctor <slug>` and `cercis errors <slug>` to inspect Wasmtime stderr, SQLite table state, and HTTP status codes.
- **On-Demand TLS check**: Test `curl "http://127.0.0.1:7900/api/v1/tls-ask?domain=notes.apps.example.com"` — HTTP `200` confirms the hostname is authorized for TLS issuance.
