///|
/// Core domain models, errors, and helper utilities for `cercis-moonbit-apps`.

#derive(Eq, @debug.Debug)
pub(all) struct CercisError {
  code : String
  message : String
}

pub fn CercisError::new(code : String, message : String) -> CercisError {
  { code, message }
}

pub fn CercisError::bad_request(message : String) -> CercisError {
  { code: "E_BAD_REQUEST", message }
}

pub fn CercisError::unauthorized(message : String) -> CercisError {
  { code: "E_UNAUTHORIZED", message }
}

pub fn CercisError::forbidden(message : String) -> CercisError {
  { code: "E_FORBIDDEN", message }
}

pub fn CercisError::not_found(message : String) -> CercisError {
  { code: "E_NOT_FOUND", message }
}

pub fn CercisError::conflict(message : String) -> CercisError {
  { code: "E_CONFLICT", message }
}

pub fn CercisError::internal(message : String) -> CercisError {
  { code: "E_INTERNAL", message }
}

pub fn CercisError::to_json_value(self : CercisError) -> Json {
  let err_obj : Map[String, Json] = Map([])
  err_obj["code"] = Json::string(self.code)
  err_obj["message"] = Json::string(self.message)
  let root : Map[String, Json] = Map([])
  root["ok"] = Json::boolean(false)
  root["error"] = Json::object(err_obj)
  Json::object(root)
}

///|
/// Current UTC epoch timestamp in milliseconds.
pub fn now_ms() -> Int64 {
  @env.now().reinterpret_as_int64()
}

///|
/// Host routing target classified from HTTP `Host` header.
#derive(Eq, @debug.Debug)
pub(all) enum HostRoute {
  ControlPlane
  ActiveApp(String)
  RevisionPreview(String, Int)
}

///|
/// Platform user role.
#derive(Eq, @debug.Debug)
pub(all) enum UserRole {
  Admin
  Member
}

pub fn UserRole::as_str(self : UserRole) -> String {
  match self {
    Admin => "admin"
    Member => "member"
  }
}

pub fn UserRole::from_str(s : String) -> UserRole {
  if s == "admin" {
    Admin
  } else {
    Member
  }
}

///|
/// Per-app end-user auth mode (`/_cercis/auth/*`).
#derive(Eq, @debug.Debug)
pub(all) enum AppAuthMode {
  None
  CercisUsers
}

pub fn AppAuthMode::as_str(self : AppAuthMode) -> String {
  match self {
    None => "none"
    CercisUsers => "cercis_users"
  }
}

pub fn AppAuthMode::from_str(s : String) -> AppAuthMode {
  if s == "cercis_users" || s == "cercis-users" {
    CercisUsers
  } else {
    None
  }
}

///|
/// Per-app `/api/*` auth enforcement policy.
#derive(Eq, @debug.Debug)
pub(all) enum AppApiProtect {
  Optional
  Required
}

pub fn AppApiProtect::as_str(self : AppApiProtect) -> String {
  match self {
    Optional => "optional"
    Required => "required"
  }
}

pub fn AppApiProtect::from_str(s : String) -> AppApiProtect {
  if s == "required" {
    Required
  } else {
    Optional
  }
}

#derive(@debug.Debug)
pub(all) struct UserRecord {
  id : Int
  username : String
  email : String
  password_hash : String
  role : UserRole
  disabled : Bool
  created_at_ms : Int64
}

pub fn UserRecord::to_public_json(self : UserRecord) -> Json {
  let m : Map[String, Json] = Map([])
  m["id"] = Json::number(self.id.to_double())
  m["username"] = Json::string(self.username)
  m["email"] = Json::string(self.email)
  m["role"] = Json::string(self.role.as_str())
  m["created_at_ms"] = Json::number(self.created_at_ms.to_double())
  Json::object(m)
}

#derive(Eq, @debug.Debug)
pub(all) struct AppSchedule {
  name : String
  every_secs : Int
  path : String
  http_method : String
  enabled : Bool
  last_run_at_ms : Int64?
  last_status : Int?
  last_error : String?
}

pub fn AppSchedule::to_json_value(self : AppSchedule) -> Json {
  let m : Map[String, Json] = Map([])
  m["name"] = Json::string(self.name)
  m["every_secs"] = Json::number(self.every_secs.to_double())
  m["path"] = Json::string(self.path)
  m["method"] = Json::string(self.http_method)
  m["enabled"] = Json::boolean(self.enabled)
  m["last_run_at_ms"] = match self.last_run_at_ms {
    Some(v) => Json::number(v.to_double())
    None => Json::null()
  }
  m["last_status"] = match self.last_status {
    Some(v) => Json::number(v.to_double())
    None => Json::null()
  }
  m["last_error"] = match self.last_error {
    Some(v) => Json::string(v)
    None => Json::null()
  }
  Json::object(m)
}

#derive(@debug.Debug)
pub(all) struct AppRecord {
  id : Int
  slug : String
  name : String
  owner_id : Int
  active_revision_seq : Int?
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

#derive(@debug.Debug)
pub(all) struct RevisionRecord {
  id : Int
  app_id : Int
  app_slug : String
  seq : Int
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
  created_by : Int
  created_at_ms : Int64
}

#derive(@debug.Debug)
pub(all) struct RuntimeLogEntry {
  timestamp_ms : Int64
  request_id : String
  app_slug : String
  revision_seq : Int
  http_method : String
  path : String
  status : Int
  duration_ms : Int
  stderr : String
}

pub fn RuntimeLogEntry::to_json_value(self : RuntimeLogEntry) -> Json {
  let m : Map[String, Json] = Map([])
  m["timestamp_ms"] = Json::number(self.timestamp_ms.to_double())
  m["request_id"] = Json::string(self.request_id)
  m["app_slug"] = Json::string(self.app_slug)
  m["revision_seq"] = Json::number(self.revision_seq.to_double())
  m["method"] = Json::string(self.http_method)
  m["path"] = Json::string(self.path)
  m["status"] = Json::number(self.status.to_double())
  m["duration_ms"] = Json::number(self.duration_ms.to_double())
  m["stderr"] = Json::string(self.stderr)
  Json::object(m)
}

#derive(@debug.Debug)
pub(all) struct ErrorLogEntry {
  timestamp_ms : Int64
  request_id : String
  app_slug : String
  revision_seq : Int
  source : String
  http_method : String
  path : String
  status : Int
  message : String
}

pub fn ErrorLogEntry::to_json_value(self : ErrorLogEntry) -> Json {
  let m : Map[String, Json] = Map([])
  m["timestamp_ms"] = Json::number(self.timestamp_ms.to_double())
  m["request_id"] = Json::string(self.request_id)
  m["app_slug"] = Json::string(self.app_slug)
  m["revision_seq"] = Json::number(self.revision_seq.to_double())
  m["source"] = Json::string(self.source)
  m["method"] = Json::string(self.http_method)
  m["path"] = Json::string(self.path)
  m["status"] = Json::number(self.status.to_double())
  m["message"] = Json::string(self.message)
  Json::object(m)
}

#derive(@debug.Debug)
pub(all) struct CliDeviceSession {
  device_code : String
  user_code : String
  client_label : String
  callback_url : String?
  status : String
  approved_user_id : Int?
  approved_username : String?
  issued_token : String?
  created_at_ms : Int64
  expires_at_ms : Int64
}

#derive(@debug.Debug)
pub(all) struct AppEndUser {
  id : String
  username : String
  email : String
  role : String
  created_at_ms : Int64
}

pub fn AppEndUser::to_json_value(self : AppEndUser) -> Json {
  let m : Map[String, Json] = Map([])
  m["id"] = Json::string(self.id)
  m["username"] = Json::string(self.username)
  m["email"] = Json::string(self.email)
  m["role"] = Json::string(self.role)
  m["created_at_ms"] = Json::number(self.created_at_ms.to_double())
  Json::object(m)
}
