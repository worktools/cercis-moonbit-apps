///|
/// Structured platform error modeled as a native MoonBit `suberror` so functions
/// can either return `Result[T, CercisError]` across HTTP/FFI boundaries or `raise`
/// it directly inside MoonBit control flow.
#derive(Eq, @debug.Debug)
pub(all) suberror CercisError {
  BadRequest(String)
  Unauthorized(String)
  Forbidden(String)
  NotFound(String)
  Conflict(String)
  Gone(String)
  Timeout(String)
  WasiTrap(String)
  Internal(String)
  Custom(code~ : String, message~ : String)
}

///|
pub fn CercisError::from_error(err : Error) -> CercisError {
  match err {
    BadRequest(m) => BadRequest(m)
    Unauthorized(m) => Unauthorized(m)
    Forbidden(m) => Forbidden(m)
    NotFound(m) => NotFound(m)
    Conflict(m) => Conflict(m)
    Gone(m) => Gone(m)
    Timeout(m) => Timeout(m)
    WasiTrap(m) => WasiTrap(m)
    Internal(m) => Internal(m)
    Custom(code~, message~) => Custom(code~, message~)
    other => Internal(other.to_string())
  }
}

///|
pub fn CercisError::new(code : String, message : String) -> CercisError {
  match code {
    "E_BAD_REQUEST" => BadRequest(message)
    "E_UNAUTHORIZED" => Unauthorized(message)
    "E_FORBIDDEN" => Forbidden(message)
    "E_NOT_FOUND" => NotFound(message)
    "E_CONFLICT" => Conflict(message)
    "E_GONE" => Gone(message)
    "E_TIMEOUT" => Timeout(message)
    "E_WASI_TRAP" => WasiTrap(message)
    "E_INTERNAL" => Internal(message)
    _ => Custom(code~, message~)
  }
}

///|
pub fn CercisError::bad_request(message : String) -> CercisError {
  BadRequest(message)
}

///|
pub fn CercisError::unauthorized(message : String) -> CercisError {
  Unauthorized(message)
}

///|
pub fn CercisError::forbidden(message : String) -> CercisError {
  Forbidden(message)
}

///|
pub fn CercisError::not_found(message : String) -> CercisError {
  NotFound(message)
}

///|
pub fn CercisError::conflict(message : String) -> CercisError {
  Conflict(message)
}

///|
pub fn CercisError::internal(message : String) -> CercisError {
  Internal(message)
}

///|
/// Machine-readable error code string (`E_BAD_REQUEST`, `E_NOT_FOUND`, etc.).
pub fn CercisError::code(self : CercisError) -> String {
  match self {
    BadRequest(_) => "E_BAD_REQUEST"
    Unauthorized(_) => "E_UNAUTHORIZED"
    Forbidden(_) => "E_FORBIDDEN"
    NotFound(_) => "E_NOT_FOUND"
    Conflict(_) => "E_CONFLICT"
    Gone(_) => "E_GONE"
    Timeout(_) => "E_TIMEOUT"
    WasiTrap(_) => "E_WASI_TRAP"
    Internal(_) => "E_INTERNAL"
    Custom(code~, ..) => code
  }
}

///|
/// Human-readable error message.
pub fn CercisError::message(self : CercisError) -> String {
  match self {
    BadRequest(m)
    | Unauthorized(m)
    | Forbidden(m)
    | NotFound(m)
    | Conflict(m)
    | Gone(m)
    | Timeout(m)
    | WasiTrap(m)
    | Internal(m) => m
    Custom(message~, ..) => message
  }
}

///|
/// Map a domain error to its canonical HTTP status code.
pub fn CercisError::http_status(self : CercisError) -> Int32 {
  match self {
    BadRequest(_) => 400
    Unauthorized(_) => 401
    Forbidden(_) => 403
    NotFound(_) => 404
    Conflict(_) => 409
    Gone(_) => 410
    WasiTrap(_) => 502
    Timeout(_) => 504
    Internal(_) | Custom(..) => 500
  }
}

///|
pub impl Show for CercisError with fn output(self, logger) {
  logger.write_string("\{self.code()}: \{self.message()}")
}

///|
/// Serialize this error into the standard Cercis JSON error envelope.
pub fn CercisError::to_json_value(self : CercisError) -> Json {
  { "ok": false, "error": { "code": self.code(), "message": self.message() } }
}

///|
/// Current UTC epoch timestamp in milliseconds.
pub fn now_ms() -> Int64 {
  @env.now().reinterpret_as_int64()
}

///|
/// Host routing target classified from an incoming HTTP `Host` header.
#derive(Eq, @debug.Debug)
pub(all) enum HostRoute {
  ControlPlane
  ActiveApp(String)
  RevisionPreview(String, Int32)
}

///|
/// Platform account role.
#derive(Eq, @debug.Debug)
pub(all) enum UserRole {
  Admin
  Member
}

///|
pub fn UserRole::as_str(self : UserRole) -> String {
  match self {
    Admin => "admin"
    Member => "member"
  }
}

///|
pub fn UserRole::from_str(s : String) -> UserRole {
  if s == "admin" {
    Admin
  } else {
    Member
  }
}

///|
/// Per-application isolated end-user auth mode (`/_cercis/auth/*`).
#derive(Eq, @debug.Debug)
pub(all) enum AppAuthMode {
  None
  CercisUsers
}

///|
pub fn AppAuthMode::as_str(self : AppAuthMode) -> String {
  match self {
    None => "none"
    CercisUsers => "cercis_users"
  }
}

///|
pub fn AppAuthMode::from_str(s : String) -> AppAuthMode {
  if s == "cercis_users" || s == "cercis-users" {
    CercisUsers
  } else {
    None
  }
}

///|
/// Per-application `/api/*` authentication enforcement policy.
#derive(Eq, @debug.Debug)
pub(all) enum AppApiProtect {
  Optional
  Required
}

///|
pub fn AppApiProtect::as_str(self : AppApiProtect) -> String {
  match self {
    Optional => "optional"
    Required => "required"
  }
}

///|
pub fn AppApiProtect::from_str(s : String) -> AppApiProtect {
  if s == "required" {
    Required
  } else {
    Optional
  }
}

///|
/// Platform user account record stored in `platform_meta.db`.
#derive(@debug.Debug)
pub(all) struct UserRecord {
  id : Int32
  username : String
  email : String
  password_hash : String
  role : UserRole
  disabled : Bool
  created_at_ms : Int64
}

///|
pub fn UserRecord::to_public_json(self : UserRecord) -> Json {
  {
    "id": self.id,
    "username": self.username,
    "email": self.email,
    "role": self.role.as_str(),
    "created_at_ms": self.created_at_ms.to_double(),
  }
}

///|
/// Periodic WASI HTTP trigger schedule attached to an application.
#derive(Eq, @debug.Debug)
pub(all) struct AppSchedule {
  name : String
  every_secs : Int32
  path : String
  http_method : String
  enabled : Bool
  last_run_at_ms : Int64?
  last_status : Int32?
  last_error : String?
}

///|
pub fn AppSchedule::to_json_value(self : AppSchedule) -> Json {
  let last_run : Json = match self.last_run_at_ms {
    Some(v) => Json::number(v.to_double())
    None => Json::null()
  }
  let last_st : Json = match self.last_status {
    Some(v) => Json::number(v.to_double())
    None => Json::null()
  }
  let last_err : Json = match self.last_error {
    Some(v) => Json::string(v)
    None => Json::null()
  }
  {
    "name": self.name,
    "every_secs": self.every_secs,
    "path": self.path,
    "method": self.http_method,
    "enabled": self.enabled,
    "last_run_at_ms": last_run,
    "last_status": last_st,
    "last_error": last_err,
  }
}

///|
/// Application metadata record.
#derive(@debug.Debug)
pub(all) struct AppRecord {
  id : Int32
  slug : String
  name : String
  owner_id : Int32
  active_revision_seq : Int32?
  prod_db_path : String
  api_prefix : String
  require_verified : Bool
  auth_mode : AppAuthMode
  auth_allow_signup : Bool
  auth_protect_api : AppApiProtect
  env_json : String
  schedules_json : String
  created_at_ms : Int64
  updated_at_ms : Int64
}

///|
/// Immutable full-stack snapshot revision record.
#derive(@debug.Debug)
pub(all) struct RevisionRecord {
  id : Int32
  app_id : Int32
  app_slug : String
  seq : Int32
  status : String
  summary : String
  frontend_sha256 : String?
  wasm_sha256 : String?
  db_path : String
  clone_mode : String
  pinned : Bool
  verified : Bool
  verify_summary : String?
  expires_at_ms : Int64?
  created_by : Int32
  created_at_ms : Int64
}

///|
/// WASI HTTP request execution log entry.
#derive(@debug.Debug)
pub(all) struct RuntimeLogEntry {
  timestamp_ms : Int64
  request_id : String
  app_slug : String
  revision_seq : Int32
  http_method : String
  path : String
  status : Int32
  duration_ms : Int32
  stderr : String
}

///|
pub fn RuntimeLogEntry::to_json_value(self : RuntimeLogEntry) -> Json {
  {
    "timestamp_ms": self.timestamp_ms.to_double(),
    "request_id": self.request_id,
    "app_slug": self.app_slug,
    "revision_seq": self.revision_seq,
    "method": self.http_method,
    "path": self.path,
    "status": self.status,
    "duration_ms": self.duration_ms,
    "stderr": self.stderr,
  }
}

///|
/// Aggregated WASI 5xx/trap/timeout or client JS error telemetry entry.
#derive(@debug.Debug)
pub(all) struct ErrorLogEntry {
  timestamp_ms : Int64
  request_id : String
  app_slug : String
  revision_seq : Int32
  source : String
  http_method : String
  path : String
  status : Int32
  message : String
}

///|
pub fn ErrorLogEntry::to_json_value(self : ErrorLogEntry) -> Json {
  {
    "timestamp_ms": self.timestamp_ms.to_double(),
    "request_id": self.request_id,
    "app_slug": self.app_slug,
    "revision_seq": self.revision_seq,
    "source": self.source,
    "method": self.http_method,
    "path": self.path,
    "status": self.status,
    "message": self.message,
  }
}

///|
/// Ephemeral browser-authorized CLI login session (`cercis login`).
#derive(@debug.Debug)
pub(all) struct CliDeviceSession {
  device_code : String
  user_code : String
  client_label : String
  callback_url : String?
  status : String
  approved_user_id : Int32?
  approved_username : String?
  issued_token : String?
  created_at_ms : Int64
  expires_at_ms : Int64
}

///|
/// Isolated per-application end-user account (`_cercis_auth_users`).
#derive(@debug.Debug)
pub(all) struct AppEndUser {
  id : String
  username : String
  email : String
  role : String
  created_at_ms : Int64
}

///|
pub fn AppEndUser::to_json_value(self : AppEndUser) -> Json {
  {
    "id": self.id,
    "username": self.username,
    "email": self.email,
    "role": self.role,
    "created_at_ms": self.created_at_ms.to_double(),
  }
}
