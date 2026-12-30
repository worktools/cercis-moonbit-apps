///|
/// Unified single-port Control Plane + Wildcard Subdomain Data Plane HTTP Server
/// built on `moonbitlang/core/async/http` + `daqing/sqlite` + WASI runner.

pub(all) struct ServerConfig {
  listen : String
  base_domain : String
  console_hosts : Array[String]
  public_scheme : String
  data_dir : String
  web_dist_dir : String?
  master_secret : String
  allow_open_registration : Bool
}

pub struct ServerState {
  config : ServerConfig
  store : @storage.PlatformStore
  db_mgr : @storage.AppDbManager
  blobs : @storage.BlobStore
  sealer : @core.SecretSealer
}

pub async fn ServerState::init(
  config : ServerConfig,
) -> Result[ServerState, @core.CercisError] {
  try {
    @fs.mkdir(config.data_dir, recursive=true, allow_existing=true)
    @fs.mkdir("\{config.data_dir}/dbs", recursive=true, allow_existing=true)
    @fs.mkdir("\{config.data_dir}/blobs", recursive=true, allow_existing=true)
  } catch {
    err =>
      return Err(
        @core.CercisError::internal(
          "init data_dir '\{config.data_dir}': \{err}",
        ),
      )
  }
  let sealer = match @core.SecretSealer::from_master_secret(config.master_secret) {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let store = match @storage.PlatformStore::open("\{config.data_dir}/platform_meta.db") {
    Ok(s) => s
    Err(e) => return Err(e)
  }
  let db_mgr = @storage.AppDbManager::new("\{config.data_dir}/dbs")
  let blobs = @storage.BlobStore::new("\{config.data_dir}/blobs")
  Ok({ config, store, db_mgr, blobs, sealer })
}

pub fn ServerState::close(self : ServerState) -> Unit {
  self.store.close()
}

pub fn ServerState::format_url(
  self : ServerState,
  subdomain : String?,
) -> String {
  let host = match subdomain {
    Some(p) => "\{p}.\{self.config.base_domain}"
    None =>
      if !self.config.console_hosts.is_empty() {
        self.config.console_hosts[0]
      } else {
        self.config.base_domain
      }
  }
  "\{self.config.public_scheme}://\{host}"
}

fn ci(name : String) -> @http.CaseInsensitiveString {
  @http.CaseInsensitiveString(name)
}

fn header_get(
  headers : Map[@http.CaseInsensitiveString, String],
  name : String,
) -> String? {
  headers.get(ci(name))
}

fn parse_int_or_zero(s : String) -> Int {
  let mut acc = 0
  for c in s {
    if c < '0' || c > '9' {
      return 0
    }
    acc = acc * 10 + (c.to_int() - '0'.to_int())
  }
  acc
}

fn strip_query(path : String) -> (String, String) {
  match path.find("?") {
    Some(idx) =>
      (
        path.clamped_view(start=0, end=idx).to_owned(),
        path.clamped_view(start=idx + 1, end=path.length()).to_owned(),
      )
    None => (path, "")
  }
}

fn query_param(query : String, key : String) -> String? {
  if query.is_empty() {
    return None
  }
  for part in query.split("&") {
    let s = part.to_owned()
    match s.find("=") {
      Some(idx) => {
        let k = s.clamped_view(start=0, end=idx).to_owned()
        let v = s.clamped_view(start=idx + 1, end=s.length()).to_owned()
        if k == key {
          return Some(v)
        }
      }
      None => ()
    }
  }
  None
}

fn json_str(m : Map[String, Json], key : String) -> String? {
  match m.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

fn json_int(m : Map[String, Json], key : String) -> Int? {
  match m.get(key) {
    Some(Number(n, ..)) => Some(n.to_int())
    _ => None
  }
}

fn json_bool(m : Map[String, Json], key : String) -> Bool? {
  match m.get(key) {
    Some(True) => Some(true)
    Some(False) => Some(false)
    _ => None
  }
}

async fn send_json(
  conn : @http.ServerConnection,
  status : Int,
  value : Json,
  extra? : Map[@http.CaseInsensitiveString, String] = Map([]),
  cookies? : Array[@http.Cookie] = [],
) -> Unit {
  let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
  hdrs[ci("content-type")] = "application/json; charset=utf-8"
  for k, v in extra {
    hdrs[k] = v
  }
  let body = @core.utf8_bytes(value.stringify())
  conn.send_response(status, reason_phrase(status), extra_headers=hdrs, cookies~)
  conn.write(body)
  conn.end_response()
}

async fn send_html(
  conn : @http.ServerConnection,
  status : Int,
  html : String,
  extra? : Map[@http.CaseInsensitiveString, String] = Map([]),
) -> Unit {
  let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
  hdrs[ci("content-type")] = "text/html; charset=utf-8"
  for k, v in extra {
    hdrs[k] = v
  }
  conn.send_response(status, reason_phrase(status), extra_headers=hdrs)
  conn.write(@core.utf8_bytes(html))
  conn.end_response()
}

async fn send_error(
  conn : @http.ServerConnection,
  err : @core.CercisError,
) -> Unit {
  let code = match err.code {
    "E_BAD_REQUEST" => 400
    "E_UNAUTHORIZED" => 401
    "E_FORBIDDEN" => 403
    "E_NOT_FOUND" => 404
    "E_CONFLICT" => 409
    "E_GONE" => 410
    "E_TIMEOUT" => 504
    _ => 500
  }
  send_json(conn, code, err.to_json_value())
}

fn reason_phrase(status : Int) -> String {
  match status {
    200 => "OK"
    201 => "Created"
    400 => "Bad Request"
    401 => "Unauthorized"
    403 => "Forbidden"
    404 => "Not Found"
    409 => "Conflict"
    410 => "Gone"
    502 => "Bad Gateway"
    504 => "Gateway Timeout"
    _ => "Internal Server Error"
  }
}

async fn read_json_body(
  conn : @http.ServerConnection,
) -> Result[Map[String, Json], @core.CercisError] {
  let raw = try {
    conn.read_all()
  } catch {
    _ => return Err(@core.CercisError::bad_request("failed to read request body"))
  }
  let text = @utf8.decode_lossy(raw)
  if text.trim().is_empty() {
    return Ok(Map([]))
  }
  let parsed = @json.parse(text) catch {
    err => return Err(@core.CercisError::bad_request("invalid JSON body: \{err}"))
  }
  match parsed {
    Object(m) => Ok(m)
    _ => Err(@core.CercisError::bad_request("JSON body must be an object"))
  }
}

fn extract_bearer(headers : Map[@http.CaseInsensitiveString, String]) -> String? {
  match header_get(headers, "authorization") {
    Some(v) => {
      let s = v.trim().to_owned()
      if s.has_prefix("Bearer ") || s.has_prefix("bearer ") {
        Some(s.clamped_view(start=7, end=s.length()).to_owned().trim().to_owned())
      } else {
        None
      }
    }
    None => None
  }
}

fn extract_cookie(
  headers : Map[@http.CaseInsensitiveString, String],
  name : String,
) -> String? {
  match header_get(headers, "cookie") {
    Some(raw) => {
      for part in raw.split(";") {
        let p = part.trim().to_owned()
        match p.find("=") {
          Some(idx) => {
            let k = p.clamped_view(start=0, end=idx).to_owned().trim().to_owned()
            let v = p.clamped_view(start=idx + 1, end=p.length()).to_owned().trim().to_owned()
            if k == name {
              return Some(v)
            }
          }
          None => ()
        }
      }
      None
    }
    None => None
  }
}

fn authenticate_platform_user(
  state : ServerState,
  headers : Map[@http.CaseInsensitiveString, String],
) -> Result[@core.UserRecord, @core.CercisError] {
  match extract_bearer(headers) {
    Some(tok) => {
      let hmac = state.sealer.hash_api_token(tok)
      match state.store.get_user_by_token_hmac(hmac) {
        Some(u) => return Ok(u)
        None =>
          match state.store.get_user_by_session_hmac(hmac) {
            Some(u) => return Ok(u)
            None => ()
          }
      }
    }
    None => ()
  }
  match extract_cookie(headers, "cercis_session") {
    Some(sess) => {
      let hmac = state.sealer.hash_api_token(sess)
      match state.store.get_user_by_session_hmac(hmac) {
        Some(u) => return Ok(u)
        None => ()
      }
    }
    None => ()
  }
  Err(@core.CercisError::unauthorized("authentication required"))
}

fn serialize_app(state : ServerState, app : @core.AppRecord) -> Json {
  let m : Map[String, Json] = Map([])
  m["id"] = Json::number(app.id.to_double())
  m["slug"] = Json::string(app.slug)
  m["name"] = Json::string(app.name)
  m["owner_id"] = Json::number(app.owner_id.to_double())
  m["active_revision_seq"] = match app.active_revision_seq {
    Some(seq) => Json::number(seq.to_double())
    None => Json::null()
  }
  m["active_url"] = Json::string(state.format_url(Some(app.slug)))
  m["api_prefix"] = Json::string(app.api_prefix)
  m["auth_mode"] = Json::string(app.auth_mode.as_str())
  m["auth_allow_signup"] = Json::boolean(app.auth_allow_signup)
  m["auth_protect_api"] = Json::string(app.auth_protect_api.as_str())
  m["schedules"] = @json.parse(app.schedules_json) catch { _ => Json::array([]) }
  m["created_at_ms"] = Json::number(app.created_at_ms.to_double())
  m["updated_at_ms"] = Json::number(app.updated_at_ms.to_double())
  Json::object(m)
}

fn serialize_rev(state : ServerState, rev : @core.RevisionRecord) -> Json {
  let m : Map[String, Json] = Map([])
  m["id"] = Json::number(rev.id.to_double())
  m["app_slug"] = Json::string(rev.app_slug)
  m["seq"] = Json::number(rev.seq.to_double())
  m["status"] = Json::string(rev.status)
  m["summary"] = Json::string(rev.summary)
  m["clone_mode"] = Json::string(rev.clone_mode)
  m["pinned"] = Json::boolean(rev.pinned)
  m["verified"] = Json::boolean(rev.verified)
  m["preview_url"] = Json::string(
    state.format_url(Some("rev\{rev.seq}--\{rev.app_slug}")),
  )
  m["created_at_ms"] = Json::number(rev.created_at_ms.to_double())
  Json::object(m)
}

///|
/// Start the unified HTTP server and background 10s cron scheduler.
pub async fn serve(state : ServerState) -> Unit raise {
  let addr = @socket.Addr::parse(state.config.listen)
  let server = @http.Server::Server(addr, reuse_addr=true)
  println(
    "cercis-moonbit-server listening on http://\{server.local_addr()} (console: \{state.format_url(None)})",
  )
  @async.with_task_group(async fn(group) {
    group.spawn_bg(async fn() {
      while true {
        @async.sleep(10000)
        run_due_schedules(state)
      }
    })
    server.run_forever(
      async fn(req, conn) { handle_request(state, req, conn) },
      allow_failure=true,
    )
  })
}

///|
/// Start the server on an ephemeral port (for integration tests) and return `(Server, actual_addr)`.
pub async fn bind_server(state : ServerState) -> (@http.Server, String) raise {
  let addr = @socket.Addr::parse(state.config.listen)
  let server = @http.Server::Server(addr, reuse_addr=true)
  let bound = server.local_addr().to_string()
  (server, bound)
}

pub async fn handle_request(
  state : ServerState,
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
) -> Unit {
  let raw_host = match header_get(req.headers, "x-cercis-host") {
    Some(h) if !h.trim().is_empty() => h.trim().to_owned()
    _ => header_get(req.headers, "host").unwrap_or("")
  }
  match
    @core.classify_host(
      raw_host,
      state.config.base_domain,
      state.config.console_hosts,
    ) {
    Ok(ControlPlane) => handle_control_plane(state, req, conn)
    Ok(ActiveApp(slug)) => handle_tenant(state, slug, None, req, conn)
    Ok(RevisionPreview(slug, seq)) =>
      handle_tenant(state, slug, Some(seq), req, conn)
    Err(e) => send_error(conn, e)
  }
}

async fn handle_control_plane(
  state : ServerState,
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
) -> Unit {
  let (path, query) = strip_query(req.path)
  let meth = req.meth

  if meth == @http.Get && path == "/api/v1/health" {
    let m : Map[String, Json] = Map([])
    m["ok"] = Json::boolean(true)
    m["engine"] = Json::string("cercis-moonbit-apps")
    m["base_domain"] = Json::string(state.config.base_domain)
    m["storage"] = Json::string("sqlite3-cow")
    send_json(conn, 200, Json::object(m))
    return
  }

  // Caddy on-demand TLS check (`/api/v1/tls-ask?domain=...`).
  if meth == @http.Get && path == "/api/v1/tls-ask" {
    let domain = query_param(query, "domain").unwrap_or("")
    match
      @core.classify_host(
        domain,
        state.config.base_domain,
        state.config.console_hosts,
      ) {
      Ok(_) => send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
      Err(e) => send_error(conn, e)
    }
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/register" {
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    if state.store.user_count() > 0 && !state.config.allow_open_registration {
      send_error(
        conn,
        @core.CercisError::forbidden("open registration is disabled"),
      )
      return
    }
    let username = json_str(body, "username").unwrap_or("")
    let email = json_str(body, "email").unwrap_or("")
    let password = json_str(body, "password").unwrap_or("")
    let phash = match @core.hash_password(password) {
      Ok(h) => h
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let user = match state.store.create_user(username, email, phash) {
      Ok(u) => u
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let (sess_tok, _) = @core.generate_api_token()
    state.store.create_web_session(
      state.sealer.hash_api_token(sess_tok),
      user.id,
    )
    let cookie = @http.Cookie::Cookie(
      "cercis_session",
      sess_tok,
      path="/",
      http_only=true,
    )
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["user"] = user.to_public_json()
    out["session_token"] = Json::string(sess_tok)
    send_json(conn, 201, Json::object(out), cookies=[cookie])
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/login" {
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let username = json_str(body, "username").unwrap_or("")
    let password = json_str(body, "password").unwrap_or("")
    let user = match state.store.get_user_by_username(username) {
      Some(u) if !u.disabled && @core.verify_password(password, u.password_hash) =>
        u
      _ => {
        send_error(
          conn,
          @core.CercisError::unauthorized("invalid username or password"),
        )
        return
      }
    }
    let (sess_tok, _) = @core.generate_api_token()
    state.store.create_web_session(
      state.sealer.hash_api_token(sess_tok),
      user.id,
    )
    let cookie = @http.Cookie::Cookie(
      "cercis_session",
      sess_tok,
      path="/",
      http_only=true,
    )
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["user"] = user.to_public_json()
    out["session_token"] = Json::string(sess_tok)
    send_json(conn, 200, Json::object(out), cookies=[cookie])
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/logout" {
    match extract_cookie(req.headers, "cercis_session") {
      Some(s) => state.store.delete_web_session(state.sealer.hash_api_token(s))
      None => ()
    }
    send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
    return
  }

  if meth == @http.Get && path == "/api/v1/auth/me" {
    let bootstrap_needed = state.store.user_count() == 0
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["bootstrap_needed"] = Json::boolean(bootstrap_needed)
    match authenticate_platform_user(state, req.headers) {
      Ok(u) => {
        out["authenticated"] = Json::boolean(true)
        out["user"] = u.to_public_json()
      }
      Err(_) => {
        out["authenticated"] = Json::boolean(false)
        out["user"] = Json::null()
      }
    }
    send_json(conn, 200, Json::object(out))
    return
  }

  // CLI Device Auth flow (`cercis login`)
  if meth == @http.Post && path == "/api/v1/auth/cli-device/start" {
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let label = json_str(body, "client_label").unwrap_or("cercis-cli")
    let cb = json_str(body, "callback_url")
    let (dev_code, user_code) = @core.generate_cli_device_codes()
    let exp = @core.now_ms() + 600000L
    match state.store.create_cli_device(dev_code, user_code, label, cb, exp) {
      Err(e) => {
        send_error(conn, e)
        return
      }
      Ok(_) => ()
    }
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["device_code"] = Json::string(dev_code)
    out["user_code"] = Json::string(user_code)
    out["authorize_url"] = Json::string(
      "\{state.format_url(None)}/#/cli-auth?code=\{user_code}",
    )
    send_json(conn, 201, Json::object(out))
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/cli-device/approve" {
    let user = match authenticate_platform_user(state, req.headers) {
      Ok(u) => u
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let code = json_str(body, "user_code").unwrap_or("")
    let (pat, prefix) = @core.generate_api_token()
    let _ = state.store.create_api_token(
      user.id,
      "cli-device",
      prefix,
      state.sealer.hash_api_token(pat),
    )
    let sealed_pat = state.sealer.seal(pat)
    match
      state.store.approve_cli_device(code, user.id, user.username, sealed_pat) {
      Ok(_) =>
        send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
      Err(e) => send_error(conn, e)
    }
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/cli-device/poll" {
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let dev_code = json_str(body, "device_code").unwrap_or("")
    match state.store.poll_cli_device(dev_code) {
      Some(s) if s.status == "approved" => {
        let raw_tok = match s.issued_token {
          Some(enc) =>
            match state.sealer.open(enc) {
              Ok(t) => t
              Err(_) => ""
            }
          None => ""
        }
        let out : Map[String, Json] = Map([])
        out["ok"] = Json::boolean(true)
        out["status"] = Json::string("approved")
        out["token"] = Json::string(raw_tok)
        out["username"] = Json::string(s.approved_username.unwrap_or(""))
        send_json(conn, 200, Json::object(out))
      }
      Some(s) => {
        let out : Map[String, Json] = Map([])
        out["ok"] = Json::boolean(true)
        out["status"] = Json::string(s.status)
        send_json(conn, 200, Json::object(out))
      }
      None =>
        send_error(conn, @core.CercisError::not_found("unknown device_code"))
    }
    return
  }

  if meth == @http.Post && path == "/api/v1/tokens" {
    let user = match authenticate_platform_user(state, req.headers) {
      Ok(u) => u
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let name = json_str(body, "name").unwrap_or("cli")
    let (tok, prefix) = @core.generate_api_token()
    match
      state.store.create_api_token(
        user.id,
        name,
        prefix,
        state.sealer.hash_api_token(tok),
      ) {
      Ok(id) => {
        let out : Map[String, Json] = Map([])
        out["ok"] = Json::boolean(true)
        out["id"] = Json::number(id.to_double())
        out["token"] = Json::string(tok)
        out["prefix"] = Json::string(prefix)
        send_json(conn, 201, Json::object(out))
      }
      Err(e) => send_error(conn, e)
    }
    return
  }

  if meth == @http.Get && path == "/api/v1/errors" {
    let _ = match authenticate_platform_user(state, req.headers) {
      Ok(u) => u
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let errs = state.store.list_error_logs(None, query_param(query, "request_id"), 30)
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["errors"] = Json::array(errs.map(fn(e) { e.to_json_value() }))
    send_json(conn, 200, Json::object(out))
    return
  }

  // Apps CRUD & sub-resources (`/api/v1/apps...`)
  if path == "/api/v1/apps" {
    let user = match authenticate_platform_user(state, req.headers) {
      Ok(u) => u
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    if meth == @http.Get {
      let apps = state.store.list_apps()
      let out : Map[String, Json] = Map([])
      out["ok"] = Json::boolean(true)
      out["apps"] = Json::array(apps.map(fn(a) { serialize_app(state, a) }))
      send_json(conn, 200, Json::object(out))
      return
    }
    if meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let slug = json_str(body, "slug").unwrap_or("")
      let name = json_str(body, "name").unwrap_or(slug)
      let api_prefix = json_str(body, "api_prefix").unwrap_or("/api/")
      let auth_mode = @core.AppAuthMode::from_str(
        json_str(body, "auth_mode").unwrap_or("none"),
      )
      let allow_signup = json_bool(body, "auth_allow_signup").unwrap_or(true)
      let protect_api = @core.AppApiProtect::from_str(
        json_str(body, "auth_protect_api").unwrap_or("optional"),
      )
      let prod_db = state.db_mgr.prod_db_path(slug)
      match state.db_mgr.ensure_app_db(prod_db) {
        Err(e) => {
          send_error(conn, e)
          return
        }
        Ok(_) => ()
      }
      match
        state.store.create_app(
          slug,
          name,
          user.id,
          prod_db,
          api_prefix,
          auth_mode,
          allow_signup,
          protect_api,
        ) {
        Ok(app) => {
          let out : Map[String, Json] = Map([])
          out["ok"] = Json::boolean(true)
          out["app"] = serialize_app(state, app)
          out["db_engine"] = Json::string("sqlite3-cow")
          send_json(conn, 201, Json::object(out))
        }
        Err(e) => send_error(conn, e)
      }
      return
    }
  }

  if path.has_prefix("/api/v1/apps/") {
    let user = match authenticate_platform_user(state, req.headers) {
      Ok(u) => u
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let rest = path.clamped_view(start=13, end=path.length()).to_owned()
    let segs : Array[String] = rest
      .split("/")
      .map(fn(v) { v.to_owned() })
      .filter(fn(s) { !s.is_empty() })
      .collect()
    if segs.is_empty() {
      send_error(conn, @core.CercisError::not_found("missing app slug"))
      return
    }
    let slug = segs[0]
    let app = match state.store.get_app_by_slug(slug) {
      Some(a) => a
      None => {
        send_error(conn, @core.CercisError::not_found("app '\{slug}' not found"))
        return
      }
    }
    handle_app_subroute(state, user, app, segs, query, meth, conn)
    return
  }

  // Fallback: serve Respo.mbt Web Console from `web_dist_dir`!
  match state.config.web_dist_dir {
    Some(dist_dir) => {
      let clean = if path == "/" || path.is_empty() {
        "index.html"
      } else {
        path.clamped_view(start=1, end=path.length()).to_owned()
      }
      let target = "\{dist_dir}/\{clean}"
      let resolved = try {
        if !clean.contains("..") && @fs.exists(target) {
          target
        } else {
          "\{dist_dir}/index.html"
        }
      } catch {
        _ => "\{dist_dir}/index.html"
      }
      try {
        let data = @fs.read_binary(resolved)
        let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
        hdrs[ci("content-type")] = @storage.guess_content_type(resolved)
        conn.send_response(200, "OK", extra_headers=hdrs)
        conn.write(data)
        conn.end_response()
      } catch {
        _ =>
          send_html(
            conn,
            200,
            "<!doctype html><html><body><h2>Cercis MoonBit Apps Control Plane</h2><p>API ready at <code>/api/v1/health</code>.</p></body></html>",
          )
      }
    }
    None =>
      send_html(
        conn,
        200,
        "<!doctype html><html><body><h2>Cercis MoonBit Apps Control Plane</h2><p>API ready at <code>/api/v1/health</code>.</p></body></html>",
      )
  }
}

async fn handle_app_subroute(
  state : ServerState,
  user : @core.UserRecord,
  app : @core.AppRecord,
  segs : Array[String],
  query : String,
  meth : @http.RequestMethod,
  conn : @http.ServerConnection,
) -> Unit {
  let n = segs.length()
  // `/api/v1/apps/{slug}`
  if n == 1 {
    if meth == @http.Get {
      let revs = state.store.list_revisions(app.id)
      let out : Map[String, Json] = Map([])
      out["ok"] = Json::boolean(true)
      out["app"] = serialize_app(state, app)
      out["revisions"] = Json::array(revs.map(fn(r) { serialize_rev(state, r) }))
      send_json(conn, 200, Json::object(out))
      return
    }
    if meth == @http.Patch {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let mode = match json_str(body, "auth_mode") {
        Some(s) => @core.AppAuthMode::from_str(s)
        None => app.auth_mode
      }
      let signup = json_bool(body, "auth_allow_signup").unwrap_or(
        app.auth_allow_signup,
      )
      let protect = match json_str(body, "auth_protect_api") {
        Some(s) => @core.AppApiProtect::from_str(s)
        None => app.auth_protect_api
      }
      state.store.update_app_settings(app.id, mode, signup, protect)
      send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
      return
    }
    if meth == @http.Delete {
      state.store.delete_app(app.id)
      send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
      return
    }
  }

  // `/api/v1/apps/{slug}/revisions`
  if n == 2 && segs[1] == "revisions" {
    if meth == @http.Get {
      let revs = state.store.list_revisions(app.id)
      let out : Map[String, Json] = Map([])
      out["ok"] = Json::boolean(true)
      out["revisions"] = Json::array(revs.map(fn(r) { serialize_rev(state, r) }))
      send_json(conn, 200, Json::object(out))
      return
    }
    if meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let seq = state.store.next_revision_seq(app.id)
      let summary = json_str(body, "summary").unwrap_or("snapshot r\{seq}")
      let allow_destructive = json_bool(body, "allow_destructive").unwrap_or(
        false,
      )
      let promote = json_bool(body, "promote").unwrap_or(false)

      // 1. Store frontend files if provided (array of {path, content_b64} or index_html).
      let mut fe_sha : String? = None
      match body.get("frontend_files") {
        Some(Array(arr)) => {
          let files : Array[(String, Bytes)] = []
          for item in arr {
            match item {
              Object(fm) =>
                match (json_str(fm, "path"), json_str(fm, "content_b64")) {
                  (Some(p), Some(b64)) =>
                    files.push((p, @lib.base64_decode(b64)))
                  _ => ()
                }
              _ => ()
            }
          }
          if !files.is_empty() {
            match state.blobs.put_frontend_files(files) {
              Ok(d) => fe_sha = Some(d)
              Err(e) => {
                send_error(conn, e)
                return
              }
            }
          }
        }
        _ =>
          match json_str(body, "index_html") {
            Some(html) =>
              match
                state.blobs.put_frontend_files([
                  ("index.html", @core.utf8_bytes(html)),
                ]) {
                Ok(d) => fe_sha = Some(d)
                Err(e) => {
                  send_error(conn, e)
                  return
                }
              }
            None => ()
          }
      }

      // 2. Store WASI `.wasm` artifact if provided.
      let mut wasm_sha : String? = None
      match json_str(body, "wasm_b64") {
        Some(b64) if !b64.is_empty() =>
          match state.blobs.put_wasm(@lib.base64_decode(b64)) {
            Ok(d) => wasm_sha = Some(d)
            Err(e) => {
              send_error(conn, e)
              return
            }
          }
        _ => ()
      }

      // 3. CoW Fork SQLite prod DB -> preview DB and apply migrations!
      let preview_db = state.db_mgr.preview_db_path(app.slug, seq)
      let clone_mode = match
        state.db_mgr.fork_db_cow(app.prod_db_path, preview_db) {
        Ok(m) => m
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let migs : Array[(String, String)] = []
      match body.get("migrations") {
        Some(Array(arr)) =>
          for item in arr {
            match item {
              Object(mm) =>
                match (json_str(mm, "name"), json_str(mm, "source")) {
                  (Some(mn), Some(ms)) => migs.push((mn, ms))
                  _ => ()
                }
              _ => ()
            }
          }
        _ => ()
      }
      let (applied, skipped) = match
        @storage.apply_sql_migrations(preview_db, migs, allow_destructive) {
        Ok(pair) => pair
        Err(e) => {
          send_error(conn, e)
          return
        }
      }

      // Optional schedules sync
      match body.get("schedules") {
        Some(Array(arr)) =>
          state.store.update_app_schedules_json(
            app.id,
            Json::array(arr).stringify(),
          )
        _ => ()
      }

      let exp_ms : Int64? = Some(@core.now_ms() + 72L * 3600L * 1000L)
      let rev = match
        state.store.insert_revision(
          app.id,
          app.slug,
          seq,
          summary,
          fe_sha,
          wasm_sha,
          preview_db,
          clone_mode,
          exp_ms,
          user.id,
        ) {
        Ok(r) => r
        Err(e) => {
          send_error(conn, e)
          return
        }
      }

      if promote {
        let _ = state.db_mgr.create_snapshot(app.slug, "pre_promote_r\{seq}")
        let _ = @storage.apply_sql_migrations(
          app.prod_db_path,
          migs,
          allow_destructive,
        )
        state.store.set_active_revision(app.id, seq)
      }

      let out : Map[String, Json] = Map([])
      out["ok"] = Json::boolean(true)
      out["promoted"] = Json::boolean(promote)
      out["active_url"] = Json::string(state.format_url(Some(app.slug)))
      out["migrations_applied"] = Json::array(
        applied.map(fn(s) { Json::string(s) }),
      )
      out["migrations_skipped"] = Json::array(
        skipped.map(fn(s) { Json::string(s) }),
      )
      out["revision"] = serialize_rev(state, rev)
      send_json(conn, 201, Json::object(out))
      return
    }
  }

  // `/api/v1/apps/{slug}/promote`
  if n == 2 && segs[1] == "promote" && meth == @http.Post {
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let seq = json_int(body, "revision_seq").unwrap_or(0)
    match state.store.get_revision(app.id, seq) {
      None => {
        send_error(conn, @core.CercisError::not_found("revision r\{seq} not found"))
        return
      }
      Some(_) => ()
    }
    let _ = state.db_mgr.create_snapshot(app.slug, "pre_promote_r\{seq}")
    state.store.set_active_revision(app.id, seq)
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["active_revision_seq"] = Json::number(seq.to_double())
    out["active_url"] = Json::string(state.format_url(Some(app.slug)))
    send_json(conn, 200, Json::object(out))
    return
  }

  // `/api/v1/apps/{slug}/rollback`
  if n == 2 && segs[1] == "rollback" && meth == @http.Post {
    let revs = state.store.list_revisions(app.id)
    let mut prev_seq : Int? = None
    for r in revs {
      if r.status == "archived" {
        prev_seq = Some(r.seq)
        break
      }
    }
    match prev_seq {
      Some(seq) => {
        state.store.set_active_revision(app.id, seq)
        let out : Map[String, Json] = Map([])
        out["ok"] = Json::boolean(true)
        out["active_revision_seq"] = Json::number(seq.to_double())
        send_json(conn, 200, Json::object(out))
      }
      None =>
        send_error(
          conn,
          @core.CercisError::bad_request("no archived revision to roll back to"),
        )
    }
    return
  }

  // `/api/v1/apps/{slug}/revisions/{seq}/verify` or `/pin` or `DELETE`
  if n >= 3 && segs[1] == "revisions" {
    if segs[2] == "prune" && meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let keep = json_int(body, "keep").unwrap_or(3)
      let revs = state.store.list_revisions(app.id)
      let mut kept = 0
      let mut pruned = 0
      for r in revs {
        if r.status == "active" || r.pinned {
          continue
        }
        if kept < keep {
          kept = kept + 1
          continue
        }
        try {
          @fs.remove(r.db_path, allow_missing=true)
        } catch {
          _ => ()
        }
        state.store.delete_revision(app.id, r.seq)
        pruned = pruned + 1
      }
      let out : Map[String, Json] = Map([])
      out["ok"] = Json::boolean(true)
      out["pruned_count"] = Json::number(pruned.to_double())
      send_json(conn, 200, Json::object(out))
      return
    }
    let seq = parse_int_or_zero(segs[2])
    if n == 3 && meth == @http.Delete {
      match state.store.get_revision(app.id, seq) {
        Some(r) if r.status != "active" => {
          try {
            @fs.remove(r.db_path, allow_missing=true)
          } catch {
            _ => ()
          }
          state.store.delete_revision(app.id, seq)
          send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
        }
        _ =>
          send_error(
            conn,
            @core.CercisError::bad_request("cannot delete active or missing revision"),
          )
      }
      return
    }
    if n == 4 && segs[3] == "verify" && meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let sum = json_str(body, "summary").unwrap_or("verified")
      state.store.mark_revision_verified(app.id, seq, sum)
      send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
      return
    }
    if n == 4 && segs[3] == "pin" && meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let pinned = json_bool(body, "pinned").unwrap_or(true)
      state.store.pin_revision(app.id, seq, pinned)
      send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
      return
    }
  }

  // `/api/v1/apps/{slug}/logs` & `/errors`
  if n == 2 && segs[1] == "logs" && meth == @http.Get {
    let logs = state.store.list_runtime_logs(
      app.slug,
      query_param(query, "request_id"),
      30,
    )
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["logs"] = Json::array(logs.map(fn(l) { l.to_json_value() }))
    send_json(conn, 200, Json::object(out))
    return
  }
  if n == 2 && segs[1] == "errors" && meth == @http.Get {
    let errs = state.store.list_error_logs(
      Some(app.slug),
      query_param(query, "request_id"),
      30,
    )
    let out : Map[String, Json] = Map([])
    out["ok"] = Json::boolean(true)
    out["errors"] = Json::array(errs.map(fn(e) { e.to_json_value() }))
    send_json(conn, 200, Json::object(out))
    return
  }

  // `/api/v1/apps/{slug}/db/{tables,query,snapshots,restore}`
  if n == 3 && segs[1] == "db" {
    let target_db = match query_param(query, "revision") {
      Some(rs) => {
        let seq = parse_int_or_zero(rs)
        match state.store.get_revision(app.id, seq) {
          Some(r) => r.db_path
          None => app.prod_db_path
        }
      }
      None => app.prod_db_path
    }
    if segs[2] == "tables" && meth == @http.Get {
      match @storage.list_app_tables(target_db) {
        Ok(tbls) => {
          let arr = tbls.map(fn(pair) {
            let (tn, cnt) = pair
            let tm : Map[String, Json] = Map([])
            tm["name"] = Json::string(tn)
            tm["rows"] = Json::number(cnt.to_double())
            Json::object(tm)
          })
          let out : Map[String, Json] = Map([])
          out["ok"] = Json::boolean(true)
          out["db_path"] = Json::string(target_db)
          out["tables"] = Json::array(arr)
          send_json(conn, 200, Json::object(out))
        }
        Err(e) => send_error(conn, e)
      }
      return
    }
    if segs[2] == "query" && meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let sql = json_str(body, "query").unwrap_or("")
      let allow_write = json_bool(body, "allow_write").unwrap_or(false)
      match @storage.query_app_sql(target_db, sql, allow_write) {
        Ok(rows) => {
          let out : Map[String, Json] = Map([])
          out["ok"] = Json::boolean(true)
          out["read_only"] = Json::boolean(!allow_write)
          out["rows"] = Json::array(rows)
          send_json(conn, 200, Json::object(out))
        }
        Err(e) => send_error(conn, e)
      }
      return
    }
    if segs[2] == "snapshots" {
      if meth == @http.Get {
        let snaps = state.db_mgr.list_snapshots(app.slug)
        let out : Map[String, Json] = Map([])
        out["ok"] = Json::boolean(true)
        out["snapshots"] = Json::array(snaps)
        send_json(conn, 200, Json::object(out))
        return
      }
      if meth == @http.Post {
        let body = match read_json_body(conn) {
          Ok(b) => b
          Err(e) => {
            send_error(conn, e)
            return
          }
        }
        let label = json_str(body, "label").unwrap_or("manual")
        match state.db_mgr.create_snapshot(app.slug, label) {
          Ok((snap_name, mode)) => {
            let out : Map[String, Json] = Map([])
            out["ok"] = Json::boolean(true)
            out["snapshot_name"] = Json::string(snap_name)
            out["clone_mode"] = Json::string(mode)
            send_json(conn, 201, Json::object(out))
          }
          Err(e) => send_error(conn, e)
        }
        return
      }
    }
    if segs[2] == "restore" && meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let snap = json_str(body, "snapshot_name").unwrap_or("")
      match state.db_mgr.restore_snapshot(app.slug, snap) {
        Ok(safety) => {
          let out : Map[String, Json] = Map([])
          out["ok"] = Json::boolean(true)
          out["restored_from"] = Json::string(snap)
          out["safety_backup_snapshot"] = Json::string(safety)
          send_json(conn, 200, Json::object(out))
        }
        Err(e) => send_error(conn, e)
      }
      return
    }
  }

  // `/api/v1/apps/{slug}/auth-users`
  if n == 2 && segs[1] == "auth-users" {
    if meth == @http.Get {
      let users = @storage.app_auth_list_users(app.prod_db_path)
      let out : Map[String, Json] = Map([])
      out["ok"] = Json::boolean(true)
      out["users"] = Json::array(users.map(fn(u) { u.to_json_value() }))
      send_json(conn, 200, Json::object(out))
      return
    }
    if meth == @http.Post {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      let uname = json_str(body, "username").unwrap_or("")
      let email = json_str(body, "email").unwrap_or("")
      let pw = json_str(body, "password").unwrap_or("")
      let role = json_str(body, "role").unwrap_or("member")
      let ph = match @core.hash_password(pw) {
        Ok(h) => h
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      match
        @storage.app_auth_create_user(app.prod_db_path, uname, email, ph, role) {
        Ok(eu) => {
          let out : Map[String, Json] = Map([])
          out["ok"] = Json::boolean(true)
          out["user"] = eu.to_json_value()
          send_json(conn, 201, Json::object(out))
        }
        Err(e) => send_error(conn, e)
      }
      return
    }
  }

  // `/api/v1/apps/{slug}/schedules`
  if n == 2 && segs[1] == "schedules" {
    if meth == @http.Get {
      let out : Map[String, Json] = Map([])
      out["ok"] = Json::boolean(true)
      out["slug"] = Json::string(app.slug)
      out["schedules"] = @json.parse(app.schedules_json) catch {
        _ => Json::array([])
      }
      send_json(conn, 200, Json::object(out))
      return
    }
    if meth == @http.Put {
      let body = match read_json_body(conn) {
        Ok(b) => b
        Err(e) => {
          send_error(conn, e)
          return
        }
      }
      match body.get("schedules") {
        Some(Array(arr)) => {
          state.store.update_app_schedules_json(
            app.id,
            Json::array(arr).stringify(),
          )
          let out : Map[String, Json] = Map([])
          out["ok"] = Json::boolean(true)
          out["schedules"] = Json::array(arr)
          send_json(conn, 200, Json::object(out))
        }
        _ =>
          send_error(
            conn,
            @core.CercisError::bad_request("missing 'schedules' array"),
          )
      }
      return
    }
  }

  send_error(
    conn,
    @core.CercisError::not_found("unknown control-plane endpoint"),
  )
}

async fn handle_tenant(
  state : ServerState,
  slug : String,
  preview_seq : Int?,
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
) -> Unit {
  let (path, _query) = strip_query(req.path)
  let meth = req.meth
  let req_id = header_get(req.headers, "x-cercis-request-id").unwrap_or(
    @core.generate_request_id(),
  )
  let wants_html = header_get(req.headers, "accept")
    .unwrap_or("")
    .contains("text/html") &&
    !path.has_prefix("/api/") &&
    !path.has_prefix("/_cercis/")

  let app = match state.store.get_app_by_slug(slug) {
    Some(a) => a
    None => {
      if wants_html {
        send_html(
          conn,
          404,
          render_html_error_page(
            "应用不存在",
            slug,
            req_id,
            "应用 '\{slug}' 尚未创建。",
            state.format_url(None),
          ),
        )
      } else {
        send_error(conn, @core.CercisError::not_found("app '\{slug}' not found"))
      }
      return
    }
  }

  let is_prod = preview_seq is None
  let target_seq = match preview_seq {
    Some(s) => s
    None =>
      match app.active_revision_seq {
        Some(s) => s
        None => {
          if wants_html {
            send_html(
              conn,
              404,
              render_html_error_page(
                "应用尚未上线",
                slug,
                req_id,
                "请先通过 cercis promote 发布主版本。",
                state.format_url(None),
              ),
            )
          } else {
            send_error(
              conn,
              @core.CercisError::not_found("no active revision for '\{slug}'"),
            )
          }
          return
        }
      }
  }

  let rev = match state.store.get_revision(app.id, target_seq) {
    Some(r) => r
    None => {
      send_error(
        conn,
        @core.CercisError::not_found("revision r\{target_seq} not found"),
      )
      return
    }
  }

  let db_path = if is_prod { app.prod_db_path } else { rev.db_path }

  // Block external access to `/_cercis/cron/*`
  if path.has_prefix("/_cercis/cron/") {
    send_error(
      conn,
      @core.CercisError::forbidden(
        "/_cercis/cron/* is reserved for internal Cercis scheduled triggers",
      ),
    )
    return
  }

  // Built-in frontend error telemetry (`POST /_cercis/telemetry/error`)
  if meth == @http.Post && path == "/_cercis/telemetry/error" {
    match read_json_body(conn) {
      Ok(b) =>
        state.store.push_error_log({
          timestamp_ms: @core.now_ms(),
          request_id: req_id,
          app_slug: app.slug,
          revision_seq: rev.seq,
          source: "client_js",
          http_method: "CLIENT",
          path: json_str(b, "path").unwrap_or("/"),
          status: 0,
          message: json_str(b, "message").unwrap_or("client error"),
        })
      Err(_) => ()
    }
    send_json(
      conn,
      200,
      Json::object(
        Map([("ok", Json::boolean(true)), ("request_id", Json::string(req_id))]),
      ),
    )
    return
  }

  // Built-in per-app end-user auth (`/_cercis/auth/*`)
  if path.has_prefix("/_cercis/auth/") {
    handle_app_auth(state, app, db_path, meth, path, req.headers, conn)
    return
  }

  // Route `/api/*` to WASI backend!
  if path.has_prefix(app.api_prefix) {
    let mut authed_user : @core.AppEndUser? = None
    match extract_bearer(req.headers) {
      Some(tok) if tok.has_prefix("cercis_u_") => {
        let hmac = state.sealer.hash_app_user_token(app.id, tok)
        authed_user = @storage.app_auth_verify_session(db_path, hmac)
      }
      _ => ()
    }
    if app.auth_mode == @core.CercisUsers &&
      app.auth_protect_api == @core.Required &&
      path != "/api/health" &&
      authed_user is None {
      send_error(
        conn,
        @core.CercisError::unauthorized("missing or invalid app bearer token"),
      )
      return
    }
    match rev.wasm_sha256 {
      Some(wsha) => {
        let raw_body = try {
          @utf8.decode_lossy(conn.read_all())
        } catch {
          _ => ""
        }
        let res = @runtime.invoke_wasi({
          app_slug: app.slug,
          revision_seq: rev.seq,
          is_production: is_prod,
          wasm_path: state.blobs.wasm_path(wsha),
          db_path,
          http_method: meth.to_string(),
          path,
          request_id: req_id,
          user_id: authed_user.map(fn(u) { u.id }),
          user_name: authed_user.map(fn(u) { u.username }),
          user_role: authed_user.map(fn(u) { u.role }),
          cron_name: None,
          body: raw_body,
          extra_env: Map([]),
        })
        match res {
          Ok(out) => {
            state.store.push_runtime_log({
              timestamp_ms: @core.now_ms(),
              request_id: req_id,
              app_slug: app.slug,
              revision_seq: rev.seq,
              http_method: meth.to_string(),
              path,
              status: out.status,
              duration_ms: out.duration_ms,
              stderr: out.stderr,
            })
            let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
            hdrs[ci("content-type")] = out.content_type
            hdrs[ci("x-cercis-request-id")] = req_id
            hdrs[ci("x-cercis-revision")] = "r\{rev.seq}"
            conn.send_response(
              out.status,
              reason_phrase(out.status),
              extra_headers=hdrs,
            )
            conn.write(out.body)
            conn.end_response()
          }
          Err(e) => {
            state.store.push_error_log({
              timestamp_ms: @core.now_ms(),
              request_id: req_id,
              app_slug: app.slug,
              revision_seq: rev.seq,
              source: "wasi_trap",
              http_method: meth.to_string(),
              path,
              status: 502,
              message: e.message,
            })
            send_error(conn, e)
          }
        }
      }
      None =>
        send_error(
          conn,
          @core.CercisError::not_found("no WASI backend deployed on r\{rev.seq}"),
        )
    }
    return
  }

  // Static frontend serving
  match rev.frontend_sha256 {
    Some(fsha) =>
      match state.blobs.read_frontend_file(fsha, path) {
        Some((data, ct)) => {
          let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
          hdrs[ci("content-type")] = ct
          hdrs[ci("x-cercis-revision")] = "r\{rev.seq}"
          hdrs[ci("x-cercis-request-id")] = req_id
          conn.send_response(200, "OK", extra_headers=hdrs)
          conn.write(data)
          conn.end_response()
        }
        None => send_error(conn, @core.CercisError::not_found("asset not found"))
      }
    None =>
      send_error(conn, @core.CercisError::not_found("no frontend deployed"))
  }
}

async fn handle_app_auth(
  state : ServerState,
  app : @core.AppRecord,
  db_path : String,
  meth : @http.RequestMethod,
  path : String,
  headers : Map[@http.CaseInsensitiveString, String],
  conn : @http.ServerConnection,
) -> Unit {
  if meth == @http.Get && path == "/_cercis/auth/ui" {
    send_html(
      conn,
      200,
      render_hosted_auth_ui(app.name, app.slug, app.auth_allow_signup),
    )
    return
  }
  if meth == @http.Post && path == "/_cercis/auth/register" {
    if !app.auth_allow_signup {
      send_error(conn, @core.CercisError::forbidden("signup is disabled"))
      return
    }
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let uname = json_str(body, "username").unwrap_or("")
    let email = json_str(body, "email").unwrap_or("")
    let pw = json_str(body, "password").unwrap_or("")
    let ph = match @core.hash_password(pw) {
      Ok(h) => h
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    match @storage.app_auth_create_user(db_path, uname, email, ph, "member") {
      Ok(u) => {
        let tok = @core.generate_app_user_token()
        @storage.app_auth_create_session(
          db_path,
          state.sealer.hash_app_user_token(app.id, tok),
          u.id,
          30L * 86400L * 1000L,
        )
        let out : Map[String, Json] = Map([])
        out["ok"] = Json::boolean(true)
        out["token"] = Json::string(tok)
        out["user"] = u.to_json_value()
        send_json(conn, 201, Json::object(out))
      }
      Err(e) => send_error(conn, e)
    }
    return
  }
  if meth == @http.Post && path == "/_cercis/auth/login" {
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let uname = json_str(body, "username").unwrap_or("")
    let pw = json_str(body, "password").unwrap_or("")
    match @storage.app_auth_authenticate(db_path, uname, pw) {
      Ok(u) => {
        let tok = @core.generate_app_user_token()
        @storage.app_auth_create_session(
          db_path,
          state.sealer.hash_app_user_token(app.id, tok),
          u.id,
          30L * 86400L * 1000L,
        )
        let out : Map[String, Json] = Map([])
        out["ok"] = Json::boolean(true)
        out["token"] = Json::string(tok)
        out["user"] = u.to_json_value()
        send_json(conn, 200, Json::object(out))
      }
      Err(e) => send_error(conn, e)
    }
    return
  }
  if meth == @http.Get && path == "/_cercis/auth/me" {
    match extract_bearer(headers) {
      Some(tok) => {
        let hmac = state.sealer.hash_app_user_token(app.id, tok)
        match @storage.app_auth_verify_session(db_path, hmac) {
          Some(u) => {
            let out : Map[String, Json] = Map([])
            out["ok"] = Json::boolean(true)
            out["user"] = u.to_json_value()
            send_json(conn, 200, Json::object(out))
          }
          None =>
            send_error(conn, @core.CercisError::unauthorized("invalid session"))
        }
      }
      None => send_error(conn, @core.CercisError::unauthorized("missing token"))
    }
    return
  }
  if meth == @http.Post && path == "/_cercis/auth/logout" {
    match extract_bearer(headers) {
      Some(tok) =>
        @storage.app_auth_delete_session(
          db_path,
          state.sealer.hash_app_user_token(app.id, tok),
        )
      None => ()
    }
    send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
    return
  }
  if meth == @http.Post && path == "/_cercis/auth/change-password" {
    let tok = match extract_bearer(headers) {
      Some(t) => t
      None => {
        send_error(conn, @core.CercisError::unauthorized("missing token"))
        return
      }
    }
    let u = match
      @storage.app_auth_verify_session(
        db_path,
        state.sealer.hash_app_user_token(app.id, tok),
      ) {
      Some(u) => u
      None => {
        send_error(conn, @core.CercisError::unauthorized("invalid session"))
        return
      }
    }
    let body = match read_json_body(conn) {
      Ok(b) => b
      Err(e) => {
        send_error(conn, e)
        return
      }
    }
    let cur_pw = json_str(body, "current_password").unwrap_or("")
    let new_pw = json_str(body, "new_password").unwrap_or("")
    match @storage.app_auth_authenticate(db_path, u.username, cur_pw) {
      Err(e) => {
        send_error(conn, e)
        return
      }
      Ok(_) => ()
    }
    match @core.hash_password(new_pw) {
      Ok(h) => {
        @storage.app_auth_update_password(db_path, u.id, h)
        send_json(conn, 200, Json::object(Map([("ok", Json::boolean(true))])))
      }
      Err(e) => send_error(conn, e)
    }
    return
  }
  send_error(conn, @core.CercisError::not_found("unknown app auth endpoint"))
}

async fn run_due_schedules(state : ServerState) -> Unit {
  let apps = state.store.list_apps()
  for app in apps {
    let active_seq = match app.active_revision_seq {
      Some(s) => s
      None => continue
    }
    let rev = match state.store.get_revision(app.id, active_seq) {
      Some(r) => r
      None => continue
    }
    let wsha = match rev.wasm_sha256 {
      Some(w) => w
      None => continue
    }
    let parsed = @json.parse(app.schedules_json) catch { _ => continue }
    match parsed {
      Array(arr) =>
        for item in arr {
          match item {
            Object(sm) => {
              let enabled = json_bool(sm, "enabled").unwrap_or(true)
              if !enabled {
                continue
              }
              let name = json_str(sm, "name").unwrap_or("job")
              let spath = json_str(sm, "path").unwrap_or("/_cercis/cron/\{name}")
              let smeth = json_str(sm, "method").unwrap_or("POST")
              let rid = @core.generate_request_id(prefix="cron")
              let _ = @runtime.invoke_wasi({
                app_slug: app.slug,
                revision_seq: rev.seq,
                is_production: true,
                wasm_path: state.blobs.wasm_path(wsha),
                db_path: app.prod_db_path,
                http_method: smeth,
                path: spath,
                request_id: rid,
                user_id: Some("system"),
                user_name: Some("cercis-cron"),
                user_role: Some("system"),
                cron_name: Some(name),
                body: "",
                extra_env: Map([]),
              })
            }
            _ => ()
          }
        }
      _ => ()
    }
  }
}
