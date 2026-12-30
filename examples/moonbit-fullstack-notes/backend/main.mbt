///|
/// Example MoonBit WASI HTTP & Cron handler (`--target wasm`) for `cercis-moonbit-apps`.
///
/// Reads standard Cercis WASI environment variables (`CERCIS_METHOD`, `CERCIS_PATH`,
/// `CERCIS_USER_NAME`, `CERCIS_CRON_NAME`, `CERCIS_REVISION`) and emits a structured
/// HTTP JSON envelope on stdout using MoonBit 1.0 JSON literal syntax.

///|
fn main {
  let meth = @env.get_env_var("CERCIS_METHOD").unwrap_or("GET")
  let path = @env.get_env_var("CERCIS_PATH").unwrap_or("/api/health")
  let user = @env.get_env_var("CERCIS_USER_NAME").unwrap_or("guest")
  let rev = @env.get_env_var("CERCIS_REVISION").unwrap_or("0")
  let cron = @env.get_env_var("CERCIS_CRON_NAME").unwrap_or("")

  let envelope : Json = if !cron.is_empty() || path.has_prefix("/_cercis/cron/") {
    {
      "status": 200,
      "content_type": "application/json; charset=utf-8",
      "body": {
        "ok": true,
        "engine": "moonbit-wasi",
        "kind": "cron",
        "schedule": cron,
        "revision": rev,
      },
    }
  } else if path == "/api/health" {
    {
      "status": 200,
      "content_type": "application/json; charset=utf-8",
      "body": {
        "ok": true,
        "engine": "moonbit-wasi",
        "status": "healthy",
        "revision": rev,
      },
    }
  } else {
    {
      "status": 200,
      "content_type": "application/json; charset=utf-8",
      "body": {
        "ok": true,
        "engine": "moonbit-wasi",
        "method": meth,
        "path": path,
        "user": user,
        "revision": rev,
      },
    }
  }
  println(envelope.stringify())
}
