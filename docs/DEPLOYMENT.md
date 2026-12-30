# Deployment Guide — Docker, Kubernetes (k3s) & Caddy On-Demand TLS

`cercis-moonbit-apps` packages the native MoonBit server (`cercis-server`), CLI (`cercis`), `respo.mbt` Web Console (`web-dist`), and `wasmtime` into a single lightweight Debian container image (`ghcr.io/worktools/cercis-moonbit-apps:latest`).

## 1. Local / Single-Node Docker

```bash
docker run -d \
  --name cercis-moonbit \
  -p 7900:7900 \
  -e CERCIS_MASTER_KEY="$(openssl rand -hex 32)" \
  -e CERCIS_BASE_DOMAIN="apps.localhost" \
  -e CERCIS_CONSOLE_HOSTS="cercis.localhost,localhost" \
  -v cercis-data:/var/lib/cercis \
  ghcr.io/worktools/cercis-moonbit-apps:latest
```

Verify health:

```bash
curl http://127.0.0.1:7900/api/v1/health
```

> **Filesystem recommendation for Linux hosts**: Format `/var/lib/cercis` on **XFS** (`mkfs.xfs -m reflink=1`) or **Btrfs** so `cp --reflink=auto` performs instant O(1) Copy-on-Write SQLite database forks. On ext4, `cercis-server` automatically falls back to transactional SQLite `VACUUM INTO` / copy.

## 2. Wildcard DNS Setup

Configure three DNS records pointing to your ingress IP:

| Record | Type | Target | Purpose |
| --- | --- | --- | --- |
| `cercis.example.com` | `A` / `AAAA` | `<server-ip>` | Web Console & `/api/v1/*` Control Plane |
| `apps.example.com` | `A` / `AAAA` | `<server-ip>` | Base apps domain |
| `*.apps.example.com` | `A` / `AAAA` | `<server-ip>` | Active apps (`notes.apps...`) & previews (`rev2--notes.apps...`) |

Notice that preview revisions use the single-level `rev<seq>--<slug>.apps.example.com` hostname convention so a single `*.apps.example.com` wildcard certificate (or Caddy On-Demand TLS via `/api/v1/tls-ask`) covers every preview revision without nested subdomain TLS issues.

## 3. Kubernetes / k3s + Caddy Deployment

1. Edit `deploy/k8s/cercis-moonbit.yaml`:
   - Replace `change-me-32-byte-high-entropy-secret` in `Secret/cercis-moonbit-secrets` (`CERCIS_MASTER_KEY`).
   - Update `CERCIS_BASE_DOMAIN` and `CERCIS_CONSOLE_HOSTS` in `Deployment/cercis-moonbit-server`.
2. Apply the Kubernetes manifest:
   ```bash
   kubectl apply -f deploy/k8s/cercis-moonbit.yaml
   ```
3. Configure Caddy in front of `cercis-moonbit.cercis-moonbit.svc.cluster.local:7900` using `deploy/caddy/Caddyfile`. Caddy calls `http://cercis-moonbit:7900/api/v1/tls-ask` before issuing any on-demand TLS certificate, preventing certificate abuse on unknown hostnames.

## 4. Environment Variables Reference

| Variable | Default | Description |
| --- | --- | --- |
| `CERCIS_MASTER_KEY` | *(dev fallback)* | Master secret (>= 16 chars) for HKDF-style PBKDF2 derivation ofChaCha20-Poly1305 secret encryption & HMAC token keys |
| `CERCIS_LISTEN` | `127.0.0.1:7900` | Bind address (`0.0.0.0:7900` in Docker/K8s) |
| `CERCIS_BASE_DOMAIN` | `apps.localhost` | Base wildcard domain for tenant apps |
| `CERCIS_CONSOLE_HOSTS` | `cercis.localhost,localhost,127.0.0.1` | Comma-separated control-plane hostnames |
| `CERCIS_PUBLIC_SCHEME` | `http` | `https` when behind Caddy TLS |
| `CERCIS_DATA_DIR` | `./data` | Persistent storage root (`platform_meta.db`, `dbs/`, `blobs/`) |
| `CERCIS_WEB_DIST` | *(optional)* | Directory containing compiled `respo.mbt` Web Console assets |
| `CERCIS_ALLOW_OPEN_REGISTRATION` | `false` | When `false`, only the first user can self-register (bootstrapping Admin) |
