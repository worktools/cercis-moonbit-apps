///|
/// Per-app SQLite CoW Database Branching, incremental SQL migrations,
/// snapshots/restore, read-only SQL queries, and isolated per-app end-user auth tables.

pub struct AppDbManager {
  dbs_dir : String
}

pub fn AppDbManager::new(dbs_dir : String) -> AppDbManager {
  { dbs_dir, }
}

pub fn AppDbManager::prod_db_path(self : AppDbManager, slug : String) -> String {
  "\{self.dbs_dir}/app_\{slug}_prod.db"
}

pub fn AppDbManager::preview_db_path(
  self : AppDbManager,
  slug : String,
  seq : Int,
) -> String {
  "\{self.dbs_dir}/app_\{slug}_r\{seq}.db"
}

pub fn AppDbManager::snapshot_db_path(
  self : AppDbManager,
  slug : String,
  label : String,
) -> String {
  let clean = label
    .trim()
    .to_owned()
    .replace_all(old="/", new="_")
    .replace_all(old=" ", new="_")
  let tag = if clean.is_empty() { "manual" } else { clean }
  "\{self.dbs_dir}/app_\{slug}_snap_\{@core.now_ms()}_\{tag}.db"
}

///|
/// Initialize an app SQLite DB with platform internal tables (`_cercis_migrations`
/// and isolated per-app end-user auth tables `_cercis_auth_*`).
pub async fn AppDbManager::ensure_app_db(
  self : AppDbManager,
  db_path : String,
) -> Result[Unit, @core.CercisError] {
  try {
    @fs.mkdir(self.dbs_dir, recursive=true, allow_existing=true)
  } catch {
    err =>
      return Err(
        @core.CercisError::internal("create dbs dir '\{self.dbs_dir}': \{err}"),
      )
  }
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None =>
      return Err(
        @core.CercisError::internal("open app sqlite db '\{db_path}' failed"),
      )
  }
  let _ = db.exec("PRAGMA journal_mode=WAL;")
  let ddl =
    #|CREATE TABLE IF NOT EXISTS _cercis_migrations (
    #|  name TEXT PRIMARY KEY,
    #|  sha256 TEXT NOT NULL,
    #|  applied_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS _cercis_auth_users (
    #|  id TEXT PRIMARY KEY,
    #|  username TEXT UNIQUE NOT NULL,
    #|  email TEXT NOT NULL DEFAULT '',
    #|  password_hash TEXT NOT NULL,
    #|  role TEXT NOT NULL DEFAULT 'member',
    #|  created_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS _cercis_auth_sessions (
    #|  token_hmac TEXT PRIMARY KEY,
    #|  user_id TEXT NOT NULL,
    #|  expires_at_ms INTEGER NOT NULL,
    #|  created_at_ms INTEGER NOT NULL
    #|);
    #|CREATE TABLE IF NOT EXISTS _cercis_auth_qr_tickets (
    #|  ticket_hmac TEXT PRIMARY KEY,
    #|  user_id TEXT NOT NULL,
    #|  expires_at_ms INTEGER NOT NULL
    #|);
  let ok = db.exec(ddl)
  db.close()
  if ok {
    Ok(())
  } else {
    Err(@core.CercisError::internal("init app db internal tables failed"))
  }
}

///|
/// Fork a SQLite database file using OS Copy-on-Write (`cp -c` on APFS / `cp --reflink=auto`
/// on Btrfs/XFS) after checkpointing WAL, falling back cleanly to a regular file copy.
pub async fn AppDbManager::fork_db_cow(
  self : AppDbManager,
  src_path : String,
  dst_path : String,
) -> Result[String, @core.CercisError] {
  let _ = self
  match @sqlite.Database::open(src_path) {
    Some(db) => {
      let _ = db.exec("PRAGMA wal_checkpoint(TRUNCATE);")
      db.close()
    }
    None =>
      return Err(
        @core.CercisError::not_found("source sqlite db '\{src_path}' not found"),
      )
  }
  // Try macOS APFS CoW (`cp -c`) first, then Linux Btrfs/XFS CoW (`cp --reflink=auto`).
  let cow_mac = try {
    let r = @process.run(
      "cp",
      ["-c", src_path, dst_path],
      stdout=@process.ProcessOutput::Discard,
      stderr=@process.ProcessOutput::Discard,
    )
    r.exit_code == 0
  } catch {
    _ => false
  }
  if cow_mac {
    return Ok("reflink")
  }
  let cow_linux = try {
    let r = @process.run(
      "cp",
      ["--reflink=always", src_path, dst_path],
      stdout=@process.ProcessOutput::Discard,
      stderr=@process.ProcessOutput::Discard,
    )
    r.exit_code == 0
  } catch {
    _ => false
  }
  if cow_linux {
    return Ok("reflink")
  }
  try {
    let data = @fs.read_binary(src_path)
    @fs.write_binary(dst_path, data, create_mode=@fs.CreateMode::CreateOrTruncate)
    Ok("copy")
  } catch {
    err =>
      Err(@core.CercisError::internal("copy sqlite db '\{src_path}': \{err}"))
  }
}

///|
/// Apply ordered checksummed SQL migration scripts (`(name, sql)`), skipping already-applied ones.
pub fn apply_sql_migrations(
  db_path : String,
  migrations : Array[(String, String)],
  allow_destructive : Bool,
) -> Result[(Array[String], Array[String]), @core.CercisError] {
  let applied : Array[String] = []
  let skipped : Array[String] = []
  if migrations.is_empty() {
    return Ok((applied, skipped))
  }
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None =>
      return Err(
        @core.CercisError::internal("open sqlite db '\{db_path}' failed"),
      )
  }
  for mig in migrations {
    let (name, sql) = mig
    let digest = @core.sha256_str_hex(sql)
    let mut already = false
    match
      db.prepare("SELECT sha256 FROM _cercis_migrations WHERE name = ?") {
      Some(stmt) => {
        let _ = stmt.bind_all([sql_text(name)])
        if stmt.step() {
          let prev = col_str(stmt, 0)
          if prev != digest {
            stmt.finalize()
            db.close()
            return Err(
              @core.CercisError::conflict(
                "migration '\{name}' checksum mismatch (already applied with different content)",
              ),
            )
          }
          already = true
        }
        stmt.finalize()
      }
      None => ()
    }
    if already {
      skipped.push(name)
      continue
    }
    if !allow_destructive {
      let findings = @core.detect_destructive_sql(sql)
      if !findings.is_empty() {
        db.close()
        return Err(
          @core.CercisError::bad_request(
            "destructive migration blocked in '\{name}': \{findings[0]} (pass allow_destructive=true to override)",
          ),
        )
      }
    }
    let _ = db.begin()
    if !db.exec(sql) {
      let _ = db.rollback()
      db.close()
      return Err(
        @core.CercisError::bad_request("migration '\{name}' SQL execution failed"),
      )
    }
    match
      db.prepare(
        "INSERT INTO _cercis_migrations (name, sha256, applied_at_ms) VALUES (?, ?, ?)",
      ) {
      Some(stmt) => {
        let _ = stmt.bind_all([
          sql_text(name),
          sql_text(digest),
          @sqlite.SqlValue::Int64(@core.now_ms()),
        ])
        let _ = stmt.execute()
        stmt.finalize()
      }
      None => ()
    }
    let _ = db.commit()
    applied.push(name)
  }
  db.close()
  Ok((applied, skipped))
}

///|
/// List user tables and their row counts in an app SQLite DB (hides `sqlite_*` and `_cercis_*`).
pub fn list_app_tables(
  db_path : String,
) -> Result[Array[(String, Int)], @core.CercisError] {
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None =>
      return Err(@core.CercisError::not_found("sqlite db '\{db_path}' not found"))
  }
  let names : Array[String] = []
  match
    db.query(
      "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT LIKE '_cercis_%' ORDER BY name",
    ) {
    Some(stmt) => {
      for row in stmt.iter() {
        names.push(col_str(row, 0))
      }
      stmt.finalize()
    }
    None => ()
  }
  let out : Array[(String, Int)] = []
  for tbl in names {
    let mut cnt = 0
    match db.query("SELECT COUNT(*) FROM \"\{tbl}\"") {
      Some(stmt) => {
        if stmt.step() {
          cnt = stmt.column_int(0)
        }
        stmt.finalize()
      }
      None => ()
    }
    out.push((tbl, cnt))
  }
  db.close()
  Ok(out)
}

///|
/// Execute a SQL query against an app DB (strictly read-only by default).
pub fn query_app_sql(
  db_path : String,
  sql : String,
  allow_write : Bool,
) -> Result[Array[Json], @core.CercisError] {
  if !allow_write && !@core.is_read_only_sql(sql) {
    return Err(
      @core.CercisError::forbidden(
        "mutating SQL blocked in read-only mode; pass allow_write=true (Owner/Admin only)",
      ),
    )
  }
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None =>
      return Err(@core.CercisError::not_found("sqlite db '\{db_path}' not found"))
  }
  let rows : Array[Json] = []
  if allow_write && !@core.is_read_only_sql(sql) {
    let ok = db.exec(sql)
    db.close()
    return if ok {
      Ok(rows)
    } else {
      Err(@core.CercisError::bad_request("SQL write execution failed"))
    }
  }
  match db.query(sql) {
    Some(stmt) => {
      let ncols = stmt.column_count()
      for row in stmt.iter() {
        let arr : Array[Json] = []
        for i = 0; i < ncols; i = i + 1 {
          let cell : Json = match row.column(i) {
            @sqlite.SqlValue::Null => Json::null()
            @sqlite.SqlValue::Int(n) => Json::number(n.to_double())
            @sqlite.SqlValue::Int64(n) => Json::number(n.to_double())
            @sqlite.SqlValue::Double(d) => Json::number(d)
            @sqlite.SqlValue::Text(b) => Json::string(@utf8.decode_lossy(b))
            @sqlite.SqlValue::Blob(b) => Json::string(@core.sha256_hex(b))
          }
          arr.push(cell)
        }
        rows.push(Json::array(arr))
      }
      stmt.finalize()
    }
    None => {
      if allow_write && db.exec(sql) {
        db.close()
        return Ok(rows)
      }
      db.close()
      return Err(@core.CercisError::bad_request("SQL query failed"))
    }
  }
  db.close()
  Ok(rows)
}

///|
/// List CoW snapshots for an application under `dbs_dir`.
pub async fn AppDbManager::list_snapshots(
  self : AppDbManager,
  slug : String,
) -> Array[Json] {
  let out : Array[Json] = []
  let prefix = "app_\{slug}_snap_"
  let entries = try {
    @fs.readdir(self.dbs_dir, sort=true)
  } catch {
    _ => []
  }
  for name in entries {
    if name.has_prefix(prefix) && name.has_suffix(".db") {
      let full = "\{self.dbs_dir}/\{name}"
      let sz = try {
        @fs.file_size(full)
      } catch {
        _ => 0L
      }
      let m : Map[String, Json] = Map([])
      m["name"] = Json::string(name)
      m["kind"] = Json::string("sqlite_cow")
      m["bytes"] = Json::number(sz.to_double())
      out.push(Json::object(m))
    }
  }
  out
}

///|
/// Create an instant CoW snapshot of `slug`'s production SQLite DB.
pub async fn AppDbManager::create_snapshot(
  self : AppDbManager,
  slug : String,
  label : String,
) -> Result[(String, String), @core.CercisError] {
  let src = self.prod_db_path(slug)
  let dst = self.snapshot_db_path(slug, label)
  match self.fork_db_cow(src, dst) {
    Ok(mode) => {
      let base = dst.clamped_view(start=self.dbs_dir.length() + 1, end=dst.length()).to_owned()
      Ok((base, mode))
    }
    Err(e) => Err(e)
  }
}

///|
/// Restore `slug`'s production SQLite DB from a named snapshot (creates a safety backup first!).
pub async fn AppDbManager::restore_snapshot(
  self : AppDbManager,
  slug : String,
  snapshot_name : String,
) -> Result[String, @core.CercisError] {
  let expected_prefix = "app_\{slug}_snap_"
  if !snapshot_name.has_prefix(expected_prefix) || snapshot_name.contains("/") {
    return Err(
      @core.CercisError::bad_request("invalid snapshot name '\{snapshot_name}'"),
    )
  }
  let snap_path = "\{self.dbs_dir}/\{snapshot_name}"
  let prod_path = self.prod_db_path(slug)
  let safety_name = match self.create_snapshot(slug, "pre_restore") {
    Ok((n, _)) => n
    Err(e) => return Err(e)
  }
  let tmp_path = "\{prod_path}.restoring"
  match self.fork_db_cow(snap_path, tmp_path) {
    Err(e) => return Err(e)
    Ok(_) => ()
  }
  try {
    @fs.remove("\{prod_path}-wal", allow_missing=true)
    @fs.remove("\{prod_path}-shm", allow_missing=true)
    @fs.rename(tmp_path, prod_path, replace=true)
  } catch {
    err =>
      return Err(
        @core.CercisError::internal("swap restored sqlite db failed: \{err}"),
      )
  }
  Ok(safety_name)
}

// --- Per-App Isolated End-User Auth (`_cercis_auth_*`) ---

pub fn app_auth_create_user(
  db_path : String,
  username : String,
  email : String,
  password_hash : String,
  role : String,
) -> Result[@core.AppEndUser, @core.CercisError] {
  let uname = username.trim().to_owned().to_lower()
  if uname.length() < 2 {
    return Err(
      @core.CercisError::bad_request("username must be at least 2 characters"),
    )
  }
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None =>
      return Err(@core.CercisError::not_found("app db '\{db_path}' not found"))
  }
  let uid = "u_\{@core.random_hex(8)}"
  let now = @core.now_ms()
  match
    db.prepare(
      "INSERT INTO _cercis_auth_users (id, username, email, password_hash, role, created_at_ms) VALUES (?, ?, ?, ?, ?, ?)",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(uid),
        sql_text(uname),
        sql_text(email.trim().to_owned()),
        sql_text(password_hash),
        sql_text(role),
        @sqlite.SqlValue::Int64(now),
      ])
      let ok = stmt.execute()
      stmt.finalize()
      db.close()
      if !ok {
        return Err(
          @core.CercisError::conflict("end-user '\{uname}' already exists"),
        )
      }
      Ok({ id: uid, username: uname, email, role, created_at_ms: now })
    }
    None => {
      db.close()
      Err(@core.CercisError::internal("prepare insert app user failed"))
    }
  }
}

pub fn app_auth_authenticate(
  db_path : String,
  username : String,
  password : String,
) -> Result[@core.AppEndUser, @core.CercisError] {
  let uname = username.trim().to_owned().to_lower()
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None =>
      return Err(@core.CercisError::not_found("app db '\{db_path}' not found"))
  }
  let found = match
    db.prepare(
      "SELECT id, username, email, password_hash, role, created_at_ms FROM _cercis_auth_users WHERE username = ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(uname)])
      let res : (@core.AppEndUser, String)? = if stmt.step() {
        let u : @core.AppEndUser = {
          id: col_str(stmt, 0),
          username: col_str(stmt, 1),
          email: col_str(stmt, 2),
          role: col_str(stmt, 4),
          created_at_ms: col_int64(stmt, 5),
        }
        Some((u, col_str(stmt, 3)))
      } else {
        None
      }
      stmt.finalize()
      res
    }
    None => None
  }
  db.close()
  match found {
    Some((u, phash)) if @core.verify_password(password, phash) => Ok(u)
    _ => Err(@core.CercisError::unauthorized("invalid username or password"))
  }
}

pub fn app_auth_create_session(
  db_path : String,
  token_hmac : String,
  user_id : String,
  ttl_ms : Int64,
) -> Unit {
  match @sqlite.Database::open(db_path) {
    Some(db) => {
      let now = @core.now_ms()
      match
        db.prepare(
          "INSERT OR REPLACE INTO _cercis_auth_sessions (token_hmac, user_id, expires_at_ms, created_at_ms) VALUES (?, ?, ?, ?)",
        ) {
        Some(stmt) => {
          let _ = stmt.bind_all([
            sql_text(token_hmac),
            sql_text(user_id),
            @sqlite.SqlValue::Int64(now + ttl_ms),
            @sqlite.SqlValue::Int64(now),
          ])
          let _ = stmt.execute()
          stmt.finalize()
        }
        None => ()
      }
      db.close()
    }
    None => ()
  }
}

pub fn app_auth_verify_session(
  db_path : String,
  token_hmac : String,
) -> @core.AppEndUser? {
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None => return None
  }
  let res = match
    db.prepare(
      "SELECT u.id, u.username, u.email, u.role, u.created_at_ms FROM _cercis_auth_sessions s JOIN _cercis_auth_users u ON u.id = s.user_id WHERE s.token_hmac = ? AND s.expires_at_ms > ?",
    ) {
    Some(stmt) => {
      let _ = stmt.bind_all([
        sql_text(token_hmac),
        @sqlite.SqlValue::Int64(@core.now_ms()),
      ])
      let u : @core.AppEndUser? = if stmt.step() {
        Some({
          id: col_str(stmt, 0),
          username: col_str(stmt, 1),
          email: col_str(stmt, 2),
          role: col_str(stmt, 3),
          created_at_ms: col_int64(stmt, 4),
        })
      } else {
        None
      }
      stmt.finalize()
      u
    }
    None => None
  }
  db.close()
  res
}

pub fn app_auth_delete_session(db_path : String, token_hmac : String) -> Unit {
  match @sqlite.Database::open(db_path) {
    Some(db) => {
      match
        db.prepare("DELETE FROM _cercis_auth_sessions WHERE token_hmac = ?") {
        Some(stmt) => {
          let _ = stmt.bind_all([sql_text(token_hmac)])
          let _ = stmt.execute()
          stmt.finalize()
        }
        None => ()
      }
      db.close()
    }
    None => ()
  }
}

pub fn app_auth_update_password(
  db_path : String,
  user_id : String,
  new_hash : String,
) -> Unit {
  match @sqlite.Database::open(db_path) {
    Some(db) => {
      match
        db.prepare(
          "UPDATE _cercis_auth_users SET password_hash = ? WHERE id = ?",
        ) {
        Some(stmt) => {
          let _ = stmt.bind_all([sql_text(new_hash), sql_text(user_id)])
          let _ = stmt.execute()
          stmt.finalize()
        }
        None => ()
      }
      db.close()
    }
    None => ()
  }
}

pub fn app_auth_list_users(db_path : String) -> Array[@core.AppEndUser] {
  let out : Array[@core.AppEndUser] = []
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None => return out
  }
  match
    db.query(
      "SELECT id, username, email, role, created_at_ms FROM _cercis_auth_users ORDER BY created_at_ms DESC",
    ) {
    Some(stmt) => {
      for row in stmt.iter() {
        out.push({
          id: col_str(row, 0),
          username: col_str(row, 1),
          email: col_str(row, 2),
          role: col_str(row, 3),
          created_at_ms: col_int64(row, 4),
        })
      }
      stmt.finalize()
    }
    None => ()
  }
  db.close()
  out
}

pub fn app_auth_delete_user(db_path : String, username : String) -> Bool {
  let db = match @sqlite.Database::open(db_path) {
    Some(d) => d
    None => return false
  }
  let ok = match
    db.prepare("DELETE FROM _cercis_auth_users WHERE username = ?") {
    Some(stmt) => {
      let _ = stmt.bind_all([sql_text(username.trim().to_owned().to_lower())])
      let r = stmt.execute()
      stmt.finalize()
      r
    }
    None => false
  }
  db.close()
  ok
}
