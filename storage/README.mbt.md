# `storage` — SQLite WAL Metadata, CoW Branching & Blob Store

`worktools/cercis_moonbit_apps/storage` provides the persistence layer for `cercis-moonbit-apps`, backed by [`daqing/sqlite`](https://mooncakes.io/docs/daqing/sqlite):

- **`PlatformStore` (`meta.mbt`)**: Platform-wide SQLite WAL metadata database (`users`, `web_sessions`, `api_tokens`, `cli_device_auth`, `apps`, `revisions`, `app_secrets`, `runtime_logs`, `error_logs`).
- **`AppDbManager` (`app_db.mbt`)**:
  - Per-application SQLite databases (`<slug>_prod.db` and `<slug>_r<seq>.db`) that naturally **scale to zero RAM** when idle.
  - Near-instant Copy-on-Write (`CoW`) revision branching (`cp -c` clonefile on macOS APFS, `cp --reflink=auto` on Linux XFS/Btrfs, with transactional SQLite `VACUUM INTO` fallback when WAL frames are active).
  - Non-destructive SQL migration guard (`DROP TABLE`, `DROP COLUMN`, `TRUNCATE` rejected unless `allow_destructive=true`).
  - Per-app isolated end-user authentication tables (`_cercis_auth_users` and `_cercis_auth_sessions`), strictly separated from platform admin accounts.
- **`BlobStore` (`blobs.mbt`)**: Content-addressed SHA-256 storage for tenant WASI `.wasm` binaries and static frontend bundles with MIME detection and SPA fallback.
