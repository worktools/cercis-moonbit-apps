///|
/// Durable ACID platform metadata store backed by SQLite3 (`daqing/sqlite`).
pub struct PlatformStore {
  db : @sqlite.Database
  db_path : String
}

///|
fn sql_text(s : String) -> @sqlite.SqlValue {
  @sqlite.SqlValue::Text(@core.utf8_bytes(s))
}

///|
fn sql_opt_text(v : String?) -> @sqlite.SqlValue {
  match v {
    Some(s) => sql_text(s)
    None => @sqlite.SqlValue::Null
  }
}

///|
fn sql_opt_int64(v : Int64?) -> @sqlite.SqlValue {
  match v {
    Some(n) => @sqlite.SqlValue::Int64(n)
    None => @sqlite.SqlValue::Null
  }
}

///|
fn col_str(stmt : @sqlite.Statement, idx : Int32) -> String {
  @utf8.decode_lossy(stmt.column_text(idx))
}

///|
fn col_opt_str(stmt : @sqlite.Statement, idx : Int32) -> String? {
  match stmt.column(idx) {
    @sqlite.SqlValue::Null => None
    @sqlite.SqlValue::Text(b) => Some(@utf8.decode_lossy(b))
    _ => Some(col_str(stmt, idx))
  }
}

///|
fn col_opt_int(stmt : @sqlite.Statement, idx : Int32) -> Int32? {
  match stmt.column(idx) {
    @sqlite.SqlValue::Null => None
    @sqlite.SqlValue::Int(n) => Some(n)
    @sqlite.SqlValue::Int64(n) => Some(n.to_int())
    _ => None
  }
}

///|
fn col_opt_int64(stmt : @sqlite.Statement, idx : Int32) -> Int64? {
  match stmt.column(idx) {
    @sqlite.SqlValue::Null => None
    @sqlite.SqlValue::Int(n) => Some(n.to_int64())
    @sqlite.SqlValue::Int64(n) => Some(n)
    _ => None
  }
}

///|
fn col_int64(stmt : @sqlite.Statement, idx : Int32) -> Int64 {
  match stmt.column(idx) {
    @sqlite.SqlValue::Int64(n) => n
    @sqlite.SqlValue::Int(n) => n.to_int64()
    _ => 0L
  }
}

///|
pub fn PlatformStore::open(
  path : String,
) -> PlatformStore raise @core.CercisError {
  let db = match @sqlite.Database::open(path) {
    Some(d) => d
    None =>
      raise @core.CercisError::internal("failed to open sqlite db '\{path}'")
  }
  let _ = db.exec("PRAGMA journal_mode=WAL;")
  let _ = db.exec("PRAGMA foreign_keys=ON;")
  let schema =
    #|CREATE TABLE IF NOT EXISTS users (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  username TEXT UNIQUE NOT NULL,
    #|  email TEXT NOT NULL,
    #|  password_hash TEXT NOT NULL,
    #|  role TEXT NOT NULL,
    #|  disabled INTEGER NOT NULL DEFAULT 0,
    #|  created_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS web_sessions (
    #|  token_hmac TEXT PRIMARY KEY,
    #|  user_id INTEGER NOT NULL,
    #|  created_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS api_tokens (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  user_id INTEGER NOT NULL,
    #|  name TEXT NOT NULL,
    #|  token_prefix TEXT NOT NULL,
    #|  token_hmac TEXT UNIQUE NOT NULL,
    #|  created_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS cli_device_auth (
    #|  device_code TEXT PRIMARY KEY,
    #|  user_code TEXT UNIQUE NOT NULL,
    #|  client_label TEXT NOT NULL,
    #|  callback_url TEXT,
    #|  status TEXT NOT NULL,
    #|  approved_user_id INTEGER,
    #|  approved_username TEXT,
    #|  issued_token TEXT,
    #|  created_at_ms INTEGER NOT NULL,
    #|  expires_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS apps (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  slug TEXT UNIQUE NOT NULL,
    #|  name TEXT NOT NULL,
    #|  owner_id INTEGER NOT NULL,
    #|  active_revision_seq INTEGER,
    #|  prod_db_path TEXT NOT NULL,
    #|  api_prefix TEXT NOT NULL DEFAULT '/api/',
    #|  require_verified INTEGER NOT NULL DEFAULT 0,
    #|  auth_mode TEXT NOT NULL DEFAULT 'none',
    #|  auth_allow_signup INTEGER NOT NULL DEFAULT 1,
    #|  auth_protect_api TEXT NOT NULL DEFAULT 'optional',
    #|  env_json TEXT NOT NULL DEFAULT '{}',
    #|  schedules_json TEXT NOT NULL DEFAULT '[]',
    #|  created_at_ms INTEGER NOT NULL,
    #|  updated_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS revisions (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  app_id INTEGER NOT NULL,
    #|  app_slug TEXT NOT NULL,
    #|  seq INTEGER NOT NULL,
    #|  status TEXT NOT NULL,
    #|  summary TEXT NOT NULL DEFAULT '',
    #|  frontend_sha256 TEXT,
    #|  wasm_sha256 TEXT,
    #|  db_path TEXT NOT NULL,
    #|  clone_mode TEXT NOT NULL DEFAULT 'copy',
    #|  pinned INTEGER NOT NULL DEFAULT 0,
    #|  verified INTEGER NOT NULL DEFAULT 0,
    #|  verify_summary TEXT,
    #|  expires_at_ms INTEGER,
    #|  created_by INTEGER NOT NULL,
    #|  created_at_ms INTEGER NOT NULL,
    #|  UNIQUE(app_id, seq)
    #|);
    #|CREATE TABLE IF NOT EXISTS runtime_logs (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  timestamp_ms INTEGER NOT NULL,
    #|  request_id TEXT NOT NULL,
    #|  app_slug TEXT NOT NULL,
    #|  revision_seq INTEGER NOT NULL,
    #|  method TEXT NOT NULL,
    #|  path TEXT NOT NULL,
    #|  status INTEGER NOT NULL,
    #|  duration_ms INTEGER NOT NULL,
    #|  stderr TEXT NOT NULL DEFAULT ''
    #|);
    #|CREATE TABLE IF NOT EXISTS error_logs (
    #|  id INTEGER PRIMARY KEY AUTOINCREMENT,
    #|  timestamp_ms INTEGER NOT NULL,
    #|  request_id TEXT NOT NULL,
    #|  app_slug TEXT NOT NULL,
    #|  revision_seq INTEGER NOT NULL,
    #|  source TEXT NOT NULL,
    #|  method TEXT NOT NULL,
    #|  path TEXT NOT NULL,
    #|  status INTEGER NOT NULL,
    #|  message TEXT NOT NULL
    #|);
  if !db.exec(schema) {
    db.close()
    raise @core.CercisError::internal(
      "failed to initialize platform_meta schema",
    )
  }
  { db, db_path: path, }
}

///|
pub fn PlatformStore::close(self : PlatformStore) -> Unit {
  self.db.close()
}

///|
pub fn PlatformStore::user_count(self : PlatformStore) -> Int32 {
  match self.db.query("SELECT COUNT(*) FROM users") {
    Some(stmt) => {
      let n = if stmt.step() { stmt.column_int(0) } else { 0 }
      stmt.finalize()
      n
    }
    None => 0
  }
}

///|
fn read_user_row(stmt : @sqlite.Statement) -> @core.UserRecord {
  {
    id: stmt.column_int(0),
    username: col_str(stmt, 1),
    email: col_str(stmt, 2),
    password_hash: col_str(stmt, 3),
    role: @core.UserRole::from_str(col_str(stmt, 4)),
    disabled: stmt.column_int(5) != 0,
    created_at_ms: col_int64(stmt, 6),
  }
}

///|
/// Register a user. The very first user automatically becomes `Admin`.
pub fn PlatformStore::create_user(
  self : PlatformStore,
  username : String,
  email : String,
  password_hash : String,
) -> @core.UserRecord raise @core.CercisError {
  let uname = username.trim().to_owned().to_lower()
  let em = email.trim().to_owned().to_lower()
  if uname.length() < 2 {
    raise @core.CercisError::bad_request(
      "username must be at least 2 characters",
    )
  }
  let role = if self.user_count() == 0 {
    @core.UserRole::Admin
  } else {
    @core.UserRole::Member
  }
  let now = @core.now_ms()
  match
    self.db.prepare(
      "INSERT INTO users (username, email, password_hash, role, disabled, created_at_ms) VALUES (?, ?, ?, ?, 0, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(uname),
        sql_text(em),
        sql_text(password_hash),
        sql_text(role.as_str()),
        @sqlite.SqlValue::Int64(now),
      ])
      let ok = stmt.execute()
      stmt.finalize()
      if !ok {
        raise @core.CercisError::conflict("username '\{uname}' already exists")
      }
    }
    None => raise @core.CercisError::internal("prepare insert user failed")
  }
  match self.get_user_by_username(uname) {
    Some(u) => u
    None =>
      raise @core.CercisError::internal("created user could not be loaded")
  }
}

///|
pub fn PlatformStore::get_user_by_username(
  self : PlatformStore,
  username : String,
) -> @core.UserRecord? {
  let uname = username.trim().to_owned().to_lower()
  match
    self.db.prepare(
      "SELECT id, username, email, password_hash, role, disabled, created_at_ms FROM users WHERE username = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(uname)])
      let res = if stmt.step() { Some(read_user_row(stmt)) } else { None }
      stmt.finalize()
      res
    }
    None => None
  }
}

///|
pub fn PlatformStore::get_user_by_id(
  self : PlatformStore,
  id : Int32,
) -> @core.UserRecord? {
  match
    self.db.prepare(
      "SELECT id, username, email, password_hash, role, disabled, created_at_ms FROM users WHERE id = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([@sqlite.SqlValue::Int(id)])
      let res = if stmt.step() { Some(read_user_row(stmt)) } else { None }
      stmt.finalize()
      res
    }
    None => None
  }
}

///|
pub fn PlatformStore::create_web_session(
  self : PlatformStore,
  token_hmac : String,
  user_id : Int32,
) -> Unit {
  match
    self.db.prepare(
      "INSERT OR REPLACE INTO web_sessions (token_hmac, user_id, created_at_ms) VALUES (?, ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(token_hmac),
        @sqlite.SqlValue::Int(user_id),
        @sqlite.SqlValue::Int64(@core.now_ms()),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::get_user_by_session_hmac(
  self : PlatformStore,
  token_hmac : String,
) -> @core.UserRecord? {
  match
    self.db.prepare("SELECT user_id FROM web_sessions WHERE token_hmac = ?") {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(token_hmac)])
      let uid = if stmt.step() { Some(stmt.column_int(0)) } else { None }
      stmt.finalize()
      match uid {
        Some(id) => self.get_user_by_id(id)
        None => None
      }
    }
    None => None
  }
}

///|
pub fn PlatformStore::delete_web_session(
  self : PlatformStore,
  token_hmac : String,
) -> Unit {
  match self.db.prepare("DELETE FROM web_sessions WHERE token_hmac = ?") {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(token_hmac)])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::create_api_token(
  self : PlatformStore,
  user_id : Int32,
  name : String,
  prefix : String,
  token_hmac : String,
) -> Int32 raise @core.CercisError {
  match
    self.db.prepare(
      "INSERT INTO api_tokens (user_id, name, token_prefix, token_hmac, created_at_ms) VALUES (?, ?, ?, ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(user_id),
        sql_text(name),
        sql_text(prefix),
        sql_text(token_hmac),
        @sqlite.SqlValue::Int64(@core.now_ms()),
      ])
      let ok = stmt.execute()
      stmt.finalize()
      if !ok {
        raise @core.CercisError::internal("insert api token failed")
      }
    }
    None => raise @core.CercisError::internal("prepare insert api token failed")
  }
  match self.db.query("SELECT last_insert_rowid()") {
    Some(stmt) => {
      let id = if stmt.step() { stmt.column_int(0) } else { 0 }
      stmt.finalize()
      id
    }
    None => 0
  }
}

///|
pub fn PlatformStore::get_user_by_token_hmac(
  self : PlatformStore,
  token_hmac : String,
) -> @core.UserRecord? {
  match self.db.prepare("SELECT user_id FROM api_tokens WHERE token_hmac = ?") {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(token_hmac)])
      let uid = if stmt.step() { Some(stmt.column_int(0)) } else { None }
      stmt.finalize()
      match uid {
        Some(id) => self.get_user_by_id(id)
        None => None
      }
    }
    None => None
  }
}

// --- CLI Browser Device Auth ---

///|
pub fn PlatformStore::create_cli_device(
  self : PlatformStore,
  device_code : String,
  user_code : String,
  client_label : String,
  callback_url : String?,
  expires_at_ms : Int64,
) -> Unit raise @core.CercisError {
  match
    self.db.prepare(
      "INSERT INTO cli_device_auth (device_code, user_code, client_label, callback_url, status, created_at_ms, expires_at_ms) VALUES (?, ?, ?, ?, 'pending', ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(device_code),
        sql_text(user_code),
        sql_text(client_label),
        sql_opt_text(callback_url),
        @sqlite.SqlValue::Int64(@core.now_ms()),
        @sqlite.SqlValue::Int64(expires_at_ms),
      ])
      let ok = stmt.execute()
      stmt.finalize()
      if ok {
        ()
      } else {
        raise @core.CercisError::internal("insert cli device session failed")
      }
    }
    None =>
      raise @core.CercisError::internal("prepare insert cli device failed")
  }
}

///|
fn read_cli_device_row(stmt : @sqlite.Statement) -> @core.CliDeviceSession {
  {
    device_code: col_str(stmt, 0),
    user_code: col_str(stmt, 1),
    client_label: col_str(stmt, 2),
    callback_url: col_opt_str(stmt, 3),
    status: col_str(stmt, 4),
    approved_user_id: col_opt_int(stmt, 5),
    approved_username: col_opt_str(stmt, 6),
    issued_token: col_opt_str(stmt, 7),
    created_at_ms: col_int64(stmt, 8),
    expires_at_ms: col_int64(stmt, 9),
  }
}

///|
pub fn PlatformStore::get_cli_device_by_user_code(
  self : PlatformStore,
  user_code : String,
) -> @core.CliDeviceSession? {
  match
    self.db.prepare(
      "SELECT device_code, user_code, client_label, callback_url, status, approved_user_id, approved_username, issued_token, created_at_ms, expires_at_ms FROM cli_device_auth WHERE user_code = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(user_code.trim().to_owned().to_upper())])
      let res = if stmt.step() { Some(read_cli_device_row(stmt)) } else { None }
      stmt.finalize()
      res
    }
    None => None
  }
}

///|
pub fn PlatformStore::approve_cli_device(
  self : PlatformStore,
  user_code : String,
  user_id : Int32,
  username : String,
  issued_token_enc : String,
) -> @core.CliDeviceSession raise @core.CercisError {
  let code = user_code.trim().to_owned().to_upper()
  let sess = match self.get_cli_device_by_user_code(code) {
    Some(s) => s
    None => raise @core.CercisError::not_found("unknown user_code")
  }
  if sess.expires_at_ms <= @core.now_ms() {
    raise @core.CercisError::bad_request("CLI login code expired")
  }
  match
    self.db.prepare(
      "UPDATE cli_device_auth SET status = 'approved', approved_user_id = ?, approved_username = ?, issued_token = ? WHERE user_code = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(user_id),
        sql_text(username),
        sql_text(issued_token_enc),
        sql_text(code),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => raise @core.CercisError::internal("approve cli device failed")
  }
  match self.get_cli_device_by_user_code(code) {
    Some(updated) => updated
    None => raise @core.CercisError::internal("reload cli device failed")
  }
}

///|
pub fn PlatformStore::poll_cli_device(
  self : PlatformStore,
  device_code : String,
) -> @core.CliDeviceSession? {
  let sess = match
    self.db.prepare(
      "SELECT device_code, user_code, client_label, callback_url, status, approved_user_id, approved_username, issued_token, created_at_ms, expires_at_ms FROM cli_device_auth WHERE device_code = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(device_code)])
      let res = if stmt.step() { Some(read_cli_device_row(stmt)) } else { None }
      stmt.finalize()
      res
    }
    None => None
  }
  match sess {
    Some(s) if s.status == "approved" => {
      match
        self.db.prepare(
          "UPDATE cli_device_auth SET status = 'consumed', issued_token = NULL WHERE device_code = ?",
        ) {
        Some(stmt) => {
          let _ = stmt.bind_all([sql_text(device_code)])
          let _ = stmt.execute()
          stmt.finalize()
        }
        None => ()
      }
      Some(s)
    }
    other => other
  }
}

// --- Apps ---

///|
fn read_app_row(stmt : @sqlite.Statement) -> @core.AppRecord {
  {
    id: stmt.column_int(0),
    slug: col_str(stmt, 1),
    name: col_str(stmt, 2),
    owner_id: stmt.column_int(3),
    active_revision_seq: col_opt_int(stmt, 4),
    prod_db_path: col_str(stmt, 5),
    api_prefix: col_str(stmt, 6),
    require_verified: stmt.column_int(7) != 0,
    auth_mode: @core.AppAuthMode::from_str(col_str(stmt, 8)),
    auth_allow_signup: stmt.column_int(9) != 0,
    auth_protect_api: @core.AppApiProtect::from_str(col_str(stmt, 10)),
    env_json: col_str(stmt, 11),
    schedules_json: col_str(stmt, 12),
    created_at_ms: col_int64(stmt, 13),
    updated_at_ms: col_int64(stmt, 14),
  }
}

///|
pub fn PlatformStore::create_app(
  self : PlatformStore,
  slug : String,
  name : String,
  owner_id : Int32,
  prod_db_path : String,
  api_prefix : String,
  auth_mode : @core.AppAuthMode,
  auth_allow_signup : Bool,
  auth_protect_api : @core.AppApiProtect,
) -> @core.AppRecord raise @core.CercisError {
  @core.validate_app_slug(slug)
  let display_name = if name.trim().is_empty() {
    slug
  } else {
    name.trim().to_owned()
  }
  let now = @core.now_ms()
  match
    self.db.prepare(
      "INSERT INTO apps (slug, name, owner_id, prod_db_path, api_prefix, auth_mode, auth_allow_signup, auth_protect_api, env_json, schedules_json, created_at_ms, updated_at_ms) VALUES (?, ?, ?, ?, ?, ?, ?, ?, '{}', '[]', ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(slug),
        sql_text(display_name),
        @sqlite.SqlValue::Int(owner_id),
        sql_text(prod_db_path),
        sql_text(api_prefix),
        sql_text(auth_mode.as_str()),
        @sqlite.SqlValue::Int(if auth_allow_signup { 1 } else { 0 }),
        sql_text(auth_protect_api.as_str()),
        @sqlite.SqlValue::Int64(now),
        @sqlite.SqlValue::Int64(now),
      ])
      let ok = stmt.execute()
      stmt.finalize()
      if !ok {
        raise @core.CercisError::conflict("app '\{slug}' already exists")
      }
    }
    None => raise @core.CercisError::internal("prepare insert app failed")
  }
  match self.get_app_by_slug(slug) {
    Some(app) => app
    None => raise @core.CercisError::internal("created app could not be loaded")
  }
}

///|
pub fn PlatformStore::get_app_by_slug(
  self : PlatformStore,
  slug : String,
) -> @core.AppRecord? {
  match
    self.db.prepare(
      "SELECT id, slug, name, owner_id, active_revision_seq, prod_db_path, api_prefix, require_verified, auth_mode, auth_allow_signup, auth_protect_api, env_json, schedules_json, created_at_ms, updated_at_ms FROM apps WHERE slug = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(slug)])
      let res = if stmt.step() { Some(read_app_row(stmt)) } else { None }
      stmt.finalize()
      res
    }
    None => None
  }
}

///|
pub fn PlatformStore::list_apps(self : PlatformStore) -> Array[@core.AppRecord] {
  let out : Array[@core.AppRecord] = []
  match
    self.db.query(
      "SELECT id, slug, name, owner_id, active_revision_seq, prod_db_path, api_prefix, require_verified, auth_mode, auth_allow_signup, auth_protect_api, env_json, schedules_json, created_at_ms, updated_at_ms FROM apps ORDER BY id ASC",
    ) {
    Some(stmt) => {
      for row in stmt.iter() {
        out.push(read_app_row(row))
      }
      stmt.finalize()
    }
    None => ()
  }
  out
}

///|
pub fn PlatformStore::update_app_settings(
  self : PlatformStore,
  app_id : Int32,
  auth_mode : @core.AppAuthMode,
  auth_allow_signup : Bool,
  auth_protect_api : @core.AppApiProtect,
) -> Unit {
  match
    self.db.prepare(
      "UPDATE apps SET auth_mode = ?, auth_allow_signup = ?, auth_protect_api = ?, updated_at_ms = ? WHERE id = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(auth_mode.as_str()),
        @sqlite.SqlValue::Int(if auth_allow_signup { 1 } else { 0 }),
        sql_text(auth_protect_api.as_str()),
        @sqlite.SqlValue::Int64(@core.now_ms()),
        @sqlite.SqlValue::Int(app_id),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::update_app_env_json(
  self : PlatformStore,
  app_id : Int32,
  env_json : String,
) -> Unit {
  match
    self.db.prepare(
      "UPDATE apps SET env_json = ?, updated_at_ms = ? WHERE id = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(env_json),
        @sqlite.SqlValue::Int64(@core.now_ms()),
        @sqlite.SqlValue::Int(app_id),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::update_app_schedules_json(
  self : PlatformStore,
  app_id : Int32,
  schedules_json : String,
) -> Unit {
  match
    self.db.prepare(
      "UPDATE apps SET schedules_json = ?, updated_at_ms = ? WHERE id = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(schedules_json),
        @sqlite.SqlValue::Int64(@core.now_ms()),
        @sqlite.SqlValue::Int(app_id),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::delete_app(self : PlatformStore, app_id : Int32) -> Unit {
  match self.db.prepare("DELETE FROM revisions WHERE app_id = ?") {
    Some(stmt) => {
      let _ = stmt.bind_all([@sqlite.SqlValue::Int(app_id)])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
  match self.db.prepare("DELETE FROM apps WHERE id = ?") {
    Some(stmt) => {
      let _ = stmt.bind_all([@sqlite.SqlValue::Int(app_id)])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

// --- Revisions ---

///|
fn read_rev_row(stmt : @sqlite.Statement) -> @core.RevisionRecord {
  {
    id: stmt.column_int(0),
    app_id: stmt.column_int(1),
    app_slug: col_str(stmt, 2),
    seq: stmt.column_int(3),
    status: col_str(stmt, 4),
    summary: col_str(stmt, 5),
    frontend_sha256: col_opt_str(stmt, 6),
    wasm_sha256: col_opt_str(stmt, 7),
    db_path: col_str(stmt, 8),
    clone_mode: col_str(stmt, 9),
    pinned: stmt.column_int(10) != 0,
    verified: stmt.column_int(11) != 0,
    verify_summary: col_opt_str(stmt, 12),
    expires_at_ms: col_opt_int64(stmt, 13),
    created_by: stmt.column_int(14),
    created_at_ms: col_int64(stmt, 15),
  }
}

///|
pub fn PlatformStore::next_revision_seq(
  self : PlatformStore,
  app_id : Int32,
) -> Int32 {
  match
    self.db.prepare(
      "SELECT COALESCE(MAX(seq), 0) + 1 FROM revisions WHERE app_id = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([@sqlite.SqlValue::Int(app_id)])
      let next = if stmt.step() { stmt.column_int(0) } else { 1 }
      stmt.finalize()
      next
    }
    None => 1
  }
}

///|
pub fn PlatformStore::insert_revision(
  self : PlatformStore,
  app_id : Int32,
  app_slug : String,
  seq : Int32,
  summary : String,
  frontend_sha256 : String?,
  wasm_sha256 : String?,
  db_path : String,
  clone_mode : String,
  expires_at_ms : Int64?,
  created_by : Int32,
) -> @core.RevisionRecord raise @core.CercisError {
  match
    self.db.prepare(
      "INSERT INTO revisions (app_id, app_slug, seq, status, summary, frontend_sha256, wasm_sha256, db_path, clone_mode, pinned, verified, expires_at_ms, created_by, created_at_ms) VALUES (?, ?, ?, 'ready', ?, ?, ?, ?, ?, 0, 0, ?, ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(app_id),
        sql_text(app_slug),
        @sqlite.SqlValue::Int(seq),
        sql_text(summary),
        sql_opt_text(frontend_sha256),
        sql_opt_text(wasm_sha256),
        sql_text(db_path),
        sql_text(clone_mode),
        sql_opt_int64(expires_at_ms),
        @sqlite.SqlValue::Int(created_by),
        @sqlite.SqlValue::Int64(@core.now_ms()),
      ])
      let ok = stmt.execute()
      stmt.finalize()
      if !ok {
        raise @core.CercisError::internal("insert revision failed")
      }
    }
    None => raise @core.CercisError::internal("prepare insert revision failed")
  }
  match self.get_revision(app_id, seq) {
    Some(r) => r
    None => raise @core.CercisError::internal("reload revision failed")
  }
}

///|
pub fn PlatformStore::get_revision(
  self : PlatformStore,
  app_id : Int32,
  seq : Int32,
) -> @core.RevisionRecord? {
  match
    self.db.prepare(
      "SELECT id, app_id, app_slug, seq, status, summary, frontend_sha256, wasm_sha256, db_path, clone_mode, pinned, verified, verify_summary, expires_at_ms, created_by, created_at_ms FROM revisions WHERE app_id = ? AND seq = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(app_id),
        @sqlite.SqlValue::Int(seq),
      ])
      let res = if stmt.step() { Some(read_rev_row(stmt)) } else { None }
      stmt.finalize()
      res
    }
    None => None
  }
}

///|
pub fn PlatformStore::list_revisions(
  self : PlatformStore,
  app_id : Int32,
) -> Array[@core.RevisionRecord] {
  let out : Array[@core.RevisionRecord] = []
  match
    self.db.prepare(
      "SELECT id, app_id, app_slug, seq, status, summary, frontend_sha256, wasm_sha256, db_path, clone_mode, pinned, verified, verify_summary, expires_at_ms, created_by, created_at_ms FROM revisions WHERE app_id = ? ORDER BY seq DESC",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([@sqlite.SqlValue::Int(app_id)])
      for row in stmt.iter() {
        out.push(read_rev_row(row))
      }
      stmt.finalize()
    }
    None => ()
  }
  out
}

///|
pub fn PlatformStore::mark_revision_verified(
  self : PlatformStore,
  app_id : Int32,
  seq : Int32,
  summary : String,
) -> Unit {
  match
    self.db.prepare(
      "UPDATE revisions SET verified = 1, verify_summary = ? WHERE app_id = ? AND seq = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(summary),
        @sqlite.SqlValue::Int(app_id),
        @sqlite.SqlValue::Int(seq),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::pin_revision(
  self : PlatformStore,
  app_id : Int32,
  seq : Int32,
  pinned : Bool,
) -> Unit {
  match
    self.db.prepare(
      "UPDATE revisions SET pinned = ?, expires_at_ms = CASE WHEN ? = 1 THEN NULL ELSE expires_at_ms END WHERE app_id = ? AND seq = ?",
    ) {
    Some(stmt) => {
      let p = if pinned { 1 } else { 0 }
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(p),
        @sqlite.SqlValue::Int(p),
        @sqlite.SqlValue::Int(app_id),
        @sqlite.SqlValue::Int(seq),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::set_active_revision(
  self : PlatformStore,
  app_id : Int32,
  seq : Int32,
) -> Unit {
  match
    self.db.prepare(
      "UPDATE revisions SET status = 'archived' WHERE app_id = ? AND status = 'active'",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([@sqlite.SqlValue::Int(app_id)])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
  match
    self.db.prepare(
      "UPDATE revisions SET status = 'active', expires_at_ms = NULL WHERE app_id = ? AND seq = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(app_id),
        @sqlite.SqlValue::Int(seq),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
  match
    self.db.prepare(
      "UPDATE apps SET active_revision_seq = ?, updated_at_ms = ? WHERE id = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(seq),
        @sqlite.SqlValue::Int64(@core.now_ms()),
        @sqlite.SqlValue::Int(app_id),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::delete_revision(
  self : PlatformStore,
  app_id : Int32,
  seq : Int32,
) -> Unit {
  match self.db.prepare("DELETE FROM revisions WHERE app_id = ? AND seq = ?") {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int(app_id),
        @sqlite.SqlValue::Int(seq),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

// --- Runtime & Error Logs ---

///|
pub fn PlatformStore::push_runtime_log(
  self : PlatformStore,
  entry : @core.RuntimeLogEntry,
) -> Unit {
  match
    self.db.prepare(
      "INSERT INTO runtime_logs (timestamp_ms, request_id, app_slug, revision_seq, method, path, status, duration_ms, stderr) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int64(entry.timestamp_ms),
        sql_text(entry.request_id),
        sql_text(entry.app_slug),
        @sqlite.SqlValue::Int(entry.revision_seq),
        sql_text(entry.http_method),
        sql_text(entry.path),
        @sqlite.SqlValue::Int(entry.status),
        @sqlite.SqlValue::Int(entry.duration_ms),
        sql_text(entry.stderr),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::list_runtime_logs(
  self : PlatformStore,
  app_slug : String,
  request_id : String?,
  limit : Int32,
) -> Array[@core.RuntimeLogEntry] {
  let out : Array[@core.RuntimeLogEntry] = []
  let (sql, params) = match request_id {
    Some(rid) =>
      (
        "SELECT timestamp_ms, request_id, app_slug, revision_seq, method, path, status, duration_ms, stderr FROM runtime_logs WHERE app_slug = ? AND request_id = ? ORDER BY id DESC LIMIT ?",
        [sql_text(app_slug), sql_text(rid), @sqlite.SqlValue::Int(limit)],
      )
    None =>
      (
        "SELECT timestamp_ms, request_id, app_slug, revision_seq, method, path, status, duration_ms, stderr FROM runtime_logs WHERE app_slug = ? ORDER BY id DESC LIMIT ?",
        [sql_text(app_slug), @sqlite.SqlValue::Int(limit)],
      )
  }
  match self.db.prepare(sql) {
    Some(stmt) => {
      let _ = stmt.bind_all(params)
      for row in stmt.iter() {
        out.push({
          timestamp_ms: col_int64(row, 0),
          request_id: col_str(row, 1),
          app_slug: col_str(row, 2),
          revision_seq: row.column_int(3),
          http_method: col_str(row, 4),
          path: col_str(row, 5),
          status: row.column_int(6),
          duration_ms: row.column_int(7),
          stderr: col_str(row, 8),
        })
      }
      stmt.finalize()
    }
    None => ()
  }
  out
}

///|
pub fn PlatformStore::push_error_log(
  self : PlatformStore,
  entry : @core.ErrorLogEntry,
) -> Unit {
  match
    self.db.prepare(
      "INSERT INTO error_logs (timestamp_ms, request_id, app_slug, revision_seq, source, method, path, status, message) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        @sqlite.SqlValue::Int64(entry.timestamp_ms),
        sql_text(entry.request_id),
        sql_text(entry.app_slug),
        @sqlite.SqlValue::Int(entry.revision_seq),
        sql_text(entry.source),
        sql_text(entry.http_method),
        sql_text(entry.path),
        @sqlite.SqlValue::Int(entry.status),
        sql_text(entry.message),
      ])
      let _ = stmt.execute()
      stmt.finalize()
    }
    None => ()
  }
}

///|
pub fn PlatformStore::list_error_logs(
  self : PlatformStore,
  app_slug : String?,
  request_id : String?,
  limit : Int32,
) -> Array[@core.ErrorLogEntry] {
  let out : Array[@core.ErrorLogEntry] = []
  let (sql, params) = match (app_slug, request_id) {
    (Some(s), Some(rid)) =>
      (
        "SELECT timestamp_ms, request_id, app_slug, revision_seq, source, method, path, status, message FROM error_logs WHERE app_slug = ? AND request_id = ? ORDER BY id DESC LIMIT ?",
        [sql_text(s), sql_text(rid), @sqlite.SqlValue::Int(limit)],
      )
    (Some(s), None) =>
      (
        "SELECT timestamp_ms, request_id, app_slug, revision_seq, source, method, path, status, message FROM error_logs WHERE app_slug = ? ORDER BY id DESC LIMIT ?",
        [sql_text(s), @sqlite.SqlValue::Int(limit)],
      )
    (None, Some(rid)) =>
      (
        "SELECT timestamp_ms, request_id, app_slug, revision_seq, source, method, path, status, message FROM error_logs WHERE request_id = ? ORDER BY id DESC LIMIT ?",
        [sql_text(rid), @sqlite.SqlValue::Int(limit)],
      )
    (None, None) =>
      (
        "SELECT timestamp_ms, request_id, app_slug, revision_seq, source, method, path, status, message FROM error_logs ORDER BY id DESC LIMIT ?",
        [@sqlite.SqlValue::Int(limit)],
      )
  }
  match self.db.prepare(sql) {
    Some(stmt) => {
      let _ = stmt.bind_all(params)
      for row in stmt.iter() {
        out.push({
          timestamp_ms: col_int64(row, 0),
          request_id: col_str(row, 1),
          app_slug: col_str(row, 2),
          revision_seq: row.column_int(3),
          source: col_str(row, 4),
          http_method: col_str(row, 5),
          path: col_str(row, 6),
          status: row.column_int(7),
          message: col_str(row, 8),
        })
      }
      stmt.finalize()
    }
    None => ()
  }
  out
}
