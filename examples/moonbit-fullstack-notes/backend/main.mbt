///|
/// Example MoonBit WASI HTTP handler (`--target wasm`) for `cercis-moonbit-apps`.
/// Reads `CERCIS_METHOD`, `CERCIS_PATH`, `CERCIS_USER_NAME` from env and emits
/// a structured HTTP JSON envelope on stdout.

fn main {
  let meth = @env.get_env_var("CERCIS_METHOD").unwrap_or("GET")
  let path = @env.get_env_var("CERCIS_PATH").unwrap_or("/api/health")
  let user = @env.get_env_var("CERCIS_USER_NAME").unwrap_or("guest")
  let rev = @env.get_env_var("CERCIS_REVISION").unwrap_or("0")

  let body_obj : Map[String, Json] = Map([
    ("ok", Json::boolean(true)),
    ("engine", Json::string("moonbit-wasi")),
    ("method", Json::string(meth)),
    ("path", Json::string(path)),
    ("user", Json::string(user)),
    ("revision", Json::string(rev)),
  ])
  let envelope : Map[String, Json] = Map([
    ("status", Json::number(200.0)),
    ("content_type", Json::string("application/json; charset=utf-8")),
    ("body", Json::object(body_obj)),
  ])
  println(Json::object(envelope).stringify())
}
