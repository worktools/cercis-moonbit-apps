///|
/// Project manifest (`cercis.json`) parsing & serialization for MoonBit full-stack apps.

#derive(@debug.Debug)
pub(all) struct CercisManifest {
  slug : String
  name : String
  api_prefix : String
  frontend_cmd : String?
  frontend_dir : String
  wasm_cmd : String?
  wasm_file : String?
  migrations_dir : String
  local_test_cmd : String?
  health_path : String
  expect_status : Int
  auth_mode : AppAuthMode
  auth_allow_signup : Bool
  auth_protect_api : AppApiProtect
  schedules : Array[AppSchedule]
}

fn json_obj_str(m : Map[String, Json], key : String) -> String? {
  match m.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

fn json_obj_int(m : Map[String, Json], key : String) -> Int? {
  match m.get(key) {
    Some(Number(n, ..)) => Some(n.to_int())
    _ => None
  }
}

fn json_obj_bool(m : Map[String, Json], key : String) -> Bool? {
  match m.get(key) {
    Some(True) => Some(true)
    Some(False) => Some(false)
    _ => None
  }
}

pub fn CercisManifest::parse_json(
  source : String,
) -> Result[CercisManifest, CercisError] {
  let parsed = @json.parse(source) catch {
    err =>
      return Err(CercisError::bad_request("invalid cercis.json: \{err}"))
  }
  let root = match parsed {
    Object(m) => m
    _ =>
      return Err(CercisError::bad_request("cercis.json root must be an object"))
  }
  let app_map = match root.get("app") {
    Some(Object(m)) => m
    _ =>
      return Err(CercisError::bad_request("cercis.json missing 'app' object"))
  }
  let slug = match json_obj_str(app_map, "slug") {
    Some(s) => s
    None =>
      return Err(CercisError::bad_request("cercis.json missing 'app.slug'"))
  }
  match validate_app_slug(slug) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  let name = json_obj_str(app_map, "name").unwrap_or(slug)
  let api_prefix = json_obj_str(app_map, "api_prefix").unwrap_or("/api/")

  let build_map : Map[String, Json] = match root.get("build") {
    Some(Object(m)) => m
    _ => Map([])
  }
  let frontend_cmd = json_obj_str(build_map, "frontend_cmd")
  let frontend_dir = json_obj_str(build_map, "frontend_dir").unwrap_or("dist")
  let wasm_cmd = json_obj_str(build_map, "wasm_cmd")
  let wasm_file = json_obj_str(build_map, "wasm_file")
  let migrations_dir = json_obj_str(build_map, "migrations_dir").unwrap_or(
    "migrations",
  )

  let test_map : Map[String, Json] = match root.get("test") {
    Some(Object(m)) => m
    _ => Map([])
  }
  let local_test_cmd = json_obj_str(test_map, "local_cmd")
  let health_path = json_obj_str(test_map, "health_path").unwrap_or(
    "/api/health",
  )
  let expect_status = json_obj_int(test_map, "expect_status").unwrap_or(200)

  let auth_map : Map[String, Json] = match root.get("auth") {
    Some(Object(m)) => m
    _ => Map([])
  }
  let auth_mode = AppAuthMode::from_str(
    json_obj_str(auth_map, "mode").unwrap_or("none"),
  )
  let auth_allow_signup = json_obj_bool(auth_map, "allow_signup").unwrap_or(
    true,
  )
  let auth_protect_api = AppApiProtect::from_str(
    json_obj_str(auth_map, "protect_api").unwrap_or("optional"),
  )

  let schedules : Array[AppSchedule] = []
  match root.get("schedules") {
    Some(Array(arr)) =>
      for item in arr {
        match item {
          Object(sm) => {
            let sname = match json_obj_str(sm, "name") {
              Some(v) => v
              None =>
                return Err(
                  CercisError::bad_request("schedule entry missing 'name'"),
                )
            }
            let secs = match json_obj_str(sm, "every") {
              Some(ev) =>
                match parse_interval_secs(ev) {
                  Ok(n) => n
                  Err(e) => return Err(e)
                }
              None =>
                match json_obj_int(sm, "every_secs") {
                  Some(n) if n >= 30 => n
                  _ =>
                    return Err(
                      CercisError::bad_request(
                        "schedule '\{sname}' requires 'every' (e.g. '1h') or 'every_secs' >= 30",
                      ),
                    )
                }
            }
            let spath = json_obj_str(sm, "path").unwrap_or(
              "/_cercis/cron/\{sname}",
            )
            let smethod = json_obj_str(sm, "method")
              .unwrap_or("POST")
              .to_upper()
            let senabled = json_obj_bool(sm, "enabled").unwrap_or(true)
            schedules.push({
              name: sname,
              every_secs: secs,
              path: spath,
              http_method: smethod,
              enabled: senabled,
              last_run_at_ms: None,
              last_status: None,
              last_error: None,
            })
          }
          _ => ()
        }
      }
    _ => ()
  }

  Ok({
    slug,
    name,
    api_prefix,
    frontend_cmd,
    frontend_dir,
    wasm_cmd,
    wasm_file,
    migrations_dir,
    local_test_cmd,
    health_path,
    expect_status,
    auth_mode,
    auth_allow_signup,
    auth_protect_api,
    schedules,
  })
}

pub fn CercisManifest::to_json_string(self : CercisManifest) -> String {
  let app_m : Map[String, Json] = Map([])
  app_m["slug"] = Json::string(self.slug)
  app_m["name"] = Json::string(self.name)
  app_m["api_prefix"] = Json::string(self.api_prefix)

  let build_m : Map[String, Json] = Map([])
  match self.frontend_cmd {
    Some(v) => build_m["frontend_cmd"] = Json::string(v)
    None => ()
  }
  build_m["frontend_dir"] = Json::string(self.frontend_dir)
  match self.wasm_cmd {
    Some(v) => build_m["wasm_cmd"] = Json::string(v)
    None => ()
  }
  match self.wasm_file {
    Some(v) => build_m["wasm_file"] = Json::string(v)
    None => ()
  }
  build_m["migrations_dir"] = Json::string(self.migrations_dir)

  let test_m : Map[String, Json] = Map([])
  match self.local_test_cmd {
    Some(v) => test_m["local_cmd"] = Json::string(v)
    None => ()
  }
  test_m["health_path"] = Json::string(self.health_path)
  test_m["expect_status"] = Json::number(self.expect_status.to_double())

  let auth_m : Map[String, Json] = Map([])
  auth_m["mode"] = Json::string(self.auth_mode.as_str())
  auth_m["allow_signup"] = Json::boolean(self.auth_allow_signup)
  auth_m["protect_api"] = Json::string(self.auth_protect_api.as_str())

  let root : Map[String, Json] = Map([])
  root["app"] = Json::object(app_m)
  root["build"] = Json::object(build_m)
  root["test"] = Json::object(test_m)
  root["auth"] = Json::object(auth_m)
  if !self.schedules.is_empty() {
    root["schedules"] = Json::array(
      self.schedules.map(fn(s) { s.to_json_value() }),
    )
  }
  Json::object(root).stringify(indent=2)
}
