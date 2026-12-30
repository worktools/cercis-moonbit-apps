# `core` — Domain Models, Wildcard Host Routing, Manifest & Crypto

`worktools/cercis_moonbit_apps/core` contains the pure-MoonBit domain and security primitives shared by `cercis-server` and the `cercis` CLI:

- **`CercisError` (`types.mbt`)**: Structured domain exception (`pub(all) suberror CercisError`) mapping directly to HTTP status codes and JSON error envelopes.
- **Wildcard subdomain router (`routing.mbt`)**: Classifies `Host` headers into `ControlPlane`, `ActiveApp(slug)`, or single-level `RevisionPreview(slug, seq)` (`rev<seq>--<slug>.<base_domain>`).
- **Manifest parser (`manifest.mbt`)**: Parses and validates `cercis.json` project manifests (`frontend`, `backend`, `migrations`, `auth`, `schedules`).
- **Cryptography (`crypto.mbt`)**: Pure-MoonBit password hashing (`PBKDF2-HMAC-SHA256`), domain-separated HMAC-SHA256 token digests, and `ChaCha20-Poly1305` AEAD secret sealing via [`cc06b/mooncry`](https://mooncakes.io/docs/cc06b/mooncry).

## Example

```mbt check
///|
test "classify wildcard hostnames and parse cercis.json" {
  let consoles = ["cercis.example.com"]
  assert_eq(
    @core.classify_host("cercis.example.com", "apps.example.com", consoles),
    @core.ControlPlane,
  )
  assert_eq(
    @core.classify_host("notes.apps.example.com", "apps.example.com", consoles),
    @core.ActiveApp("notes"),
  )
  assert_eq(
    @core.classify_host(
      "rev3--notes.apps.example.com", "apps.example.com", consoles,
    ),
    @core.RevisionPreview("notes", 3),
  )

  let manifest = @core.CercisManifest::parse_json(
    "{\"app\":{\"slug\":\"notes\",\"name\":\"MoonBit Notes\"},\"auth\":{\"mode\":\"cercis_users\"}}",
  )
  assert_eq(manifest.slug, "notes")
  assert_eq(manifest.auth_mode, @core.CercisUsers)
}
```
