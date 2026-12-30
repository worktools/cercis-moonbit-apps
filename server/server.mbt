///|
/// Unified single-port Control Plane + Wildcard Subdomain Data Plane HTTP Server
/// built on `moonbitlang/core/async/http` + `daqing/sqlite` + WASI runner.
///
/// Uses idiomatic MoonBit 1.0 direct-style `raise @core.CercisError` error handling,
/// catching domain errors once at the HTTP request boundary.

///|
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

///|
pub struct ServerState {
  config : ServerConfig
  store : @storage.PlatformStore
  db_mgr : @storage.AppDbManager
  blobs : @storage.BlobStore
  sealer : @core.SecretSealer
  schedule_last_runs : Map[String, Int64]
}

///|
pub async fn ServerState::init(
  config : ServerConfig,
) -> ServerState raise @core.CercisError {
  try {
    @fs.mkdir(config.data_dir, recursive=true, allow_existing=true)
    @fs.mkdir("\{config.data_dir}/dbs", recursive=true, allow_existing=true)
    @fs.mkdir("\{config.data_dir}/blobs", recursive=true, allow_existing=true)
  } catch {
    err =>
      raise @core.CercisError::internal(
        "init data_dir '\{config.data_dir}': \{err}",
      )
  }
  let sealer = @core.SecretSealer::from_master_secret(config.master_secret)
  let store = @storage.PlatformStore::open(
    "\{config.data_dir}/platform_meta.db",
  )
  let db_mgr = @storage.AppDbManager::new("\{config.data_dir}/dbs")
  let blobs = @storage.BlobStore::new("\{config.data_dir}/blobs")
  { config, store, db_mgr, blobs, sealer, schedule_last_runs: Map([]), }
}

///|
pub fn ServerState::close(self : ServerState) -> Unit {
  self.store.close()
}

///|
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

///|
fn ci(name : String) -> @http.CaseInsensitiveString {
  @http.CaseInsensitiveString(name)
}

///|
fn header_get(
  headers : Map[@http.CaseInsensitiveString, String],
  name : String,
) -> String? {
  headers.get(ci(name))
}

///|
fn parse_int_or_zero(s : String) -> Int32 {
  let mut acc = 0
  for c in s {
    if c < '0' || c > '9' {
      return 0
    }
    acc = acc * 10 + (c.to_int() - '0'.to_int())
  }
  acc
}

///|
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

///|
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

///|
fn json_str(m : Map[String, Json], key : String) -> String? {
  match m.get(key) {
    Some(String(s)) => Some(s)
    _ => None
  }
}

///|
fn json_int(m : Map[String, Json], key : String) -> Int32? {
  match m.get(key) {
    Some(Number(n, ..)) => Some(n.to_int())
    _ => None
  }
}

///|
fn json_bool(m : Map[String, Json], key : String) -> Bool? {
  match m.get(key) {
    Some(True) => Some(true)
    Some(False) => Some(false)
    _ => None
  }
}

///|
async fn send_json(
  conn : @http.ServerConnection,
  status : Int32,
  value : Json,
  extra~ : Map[@http.CaseInsensitiveString, String] = Map([]),
  cookies~ : Array[@http.Cookie] = [],
) -> Unit {
  let hdrs : Map[@http.CaseInsensitiveString, String] = Map([])
  hdrs[ci("content-type")] = "application/json; charset=utf-8"
  for k, v in extra {
    hdrs[k] = v
  }
  let body = @core.utf8_bytes(value.stringify())
  conn.send_response(
    status,
    reason_phrase(status),
    extra_headers=hdrs,
    cookies~,
  )
  conn.write(body)
  conn.end_response()
}

///|
async fn send_html(
  conn : @http.ServerConnection,
  status : Int32,
  html : String,
  extra~ : Map[@http.CaseInsensitiveString, String] = Map([]),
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

///|
async fn send_error(
  conn : @http.ServerConnection,
  err : @core.CercisError,
) -> Unit {
  send_json(conn, err.http_status(), err.to_json_value())
}

///|
fn reason_phrase(status : Int32) -> String {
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

///|
async fn read_json_body(
  conn : @http.ServerConnection,
) -> Map[String, Json] raise @core.CercisError {
  let raw = conn.read_all() catch {
    _ => raise @core.CercisError::bad_request("failed to read request body")
  }
  let text = @utf8.decode_lossy(raw)
  if text.trim().is_empty() {
    return Map([])
  }
  let parsed = @json.parse(text) catch {
    err => raise @core.CercisError::bad_request("invalid JSON body: \{err}")
  }
  match parsed {
    Object(m) => m
    _ => raise @core.CercisError::bad_request("JSON body must be an object")
  }
}

///|
fn extract_bearer(
  headers : Map[@http.CaseInsensitiveString, String],
) -> String? {
  match header_get(headers, "authorization") {
    Some(v) => {
      let s = v.trim().to_owned()
      if s.has_prefix("Bearer ") || s.has_prefix("bearer ") {
        Some(
          s.clamped_view(start=7, end=s.length()).to_owned().trim().to_owned(),
        )
      } else {
        None
      }
    }
    None => None
  }
}

///|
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
            let k = p
              .clamped_view(start=0, end=idx)
              .to_owned()
              .trim()
              .to_owned()
            let v = p
              .clamped_view(start=idx + 1, end=p.length())
              .to_owned()
              .trim()
              .to_owned()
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

///|
fn authenticate_platform_user(
  state : ServerState,
  headers : Map[@http.CaseInsensitiveString, String],
) -> @core.UserRecord raise @core.CercisError {
  match extract_bearer(headers) {
    Some(tok) => {
      let hmac = state.sealer.hash_api_token(tok)
      match state.store.get_user_by_token_hmac(hmac) {
        Some(u) => return u
        None =>
          match state.store.get_user_by_session_hmac(hmac) {
            Some(u) => return u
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
        Some(u) => return u
        None => ()
      }
    }
    None => ()
  }
  raise @core.CercisError::unauthorized("authentication required")
}

///|
fn serialize_app(state : ServerState, app : @core.AppRecord) -> Json {
  let active_rev : Json = match app.active_revision_seq {
    Some(seq) => Json::number(seq.to_double())
    None => Json::null()
  }
  let scheds : Json = @json.parse(app.schedules_json) catch {
    _ => Json::array([])
  }
  {
    "id": app.id,
    "slug": app.slug,
    "name": app.name,
    "owner_id": app.owner_id,
    "active_revision_seq": active_rev,
    "active_url": state.format_url(Some(app.slug)),
    "api_prefix": app.api_prefix,
    "auth_mode": app.auth_mode.as_str(),
    "auth_allow_signup": app.auth_allow_signup,
    "auth_protect_api": app.auth_protect_api.as_str(),
    "schedules": scheds,
    "created_at_ms": app.created_at_ms.to_double(),
    "updated_at_ms": app.updated_at_ms.to_double(),
  }
}

///|
fn serialize_rev(state : ServerState, rev : @core.RevisionRecord) -> Json {
  {
    "id": rev.id,
    "app_slug": rev.app_slug,
    "seq": rev.seq,
    "status": rev.status,
    "summary": rev.summary,
    "clone_mode": rev.clone_mode,
    "pinned": rev.pinned,
    "verified": rev.verified,
    "preview_url": state.format_url(Some("rev\{rev.seq}--\{rev.app_slug}")),
    "created_at_ms": rev.created_at_ms.to_double(),
  }
}

///|
/// Start the unified HTTP server and adaptive Scale-to-Zero cron scheduler.
pub async fn serve(state : ServerState) -> Unit {
  let addr = @socket.Addr::parse(state.config.listen)
  let server = @http.Server::Server(addr, reuse_addr=true)
  println(
    "cercis-moonbit-server listening on http://\{server.local_addr()} (console: \{state.format_url(None)})",
  )
  @async.with_task_group(async fn(group) {
    group.spawn_bg(async fn() {
      while true {
        let sleep_ms = run_due_schedules(state)
        @async.sleep(sleep_ms)
      }
    })
    server.run_forever(
      async fn(req, conn) { handle_request(state, req, conn) },
      allow_failure=true,
    )
  })
}

///|
/// Bind the server on `state.config.listen` (supports `:0` ephemeral ports in tests).
pub async fn bind_server(state : ServerState) -> (@http.Server, String) {
  let addr = @socket.Addr::parse(state.config.listen)
  let server = @http.Server::Server(addr, reuse_addr=true)
  let bound = server.local_addr().to_string()
  (server, bound)
}

///|
pub async fn handle_request(
  state : ServerState,
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
) -> Unit {
  let raw_host = match header_get(req.headers, "x-cercis-host") {
    Some(h) if !h.trim().is_empty() => h.trim().to_owned()
    _ => header_get(req.headers, "host").unwrap_or("")
  }
  try {
    match
      @core.classify_host(
        raw_host,
        state.config.base_domain,
        state.config.console_hosts,
      ) {
      ControlPlane => handle_control_plane(state, req, conn)
      ActiveApp(slug) => handle_tenant(state, slug, None, req, conn)
      RevisionPreview(slug, seq) =>
        handle_tenant(state, slug, Some(seq), req, conn)
    }
  } catch {
    err => send_error(conn, @core.CercisError::from_error(err))
  }
}

///|
async fn handle_control_plane(
  state : ServerState,
  req : @http.RequestHeader,
  conn : @http.ServerConnection,
) -> Unit {
  let (path, query) = strip_query(req.path)
  let meth = req.meth

  if meth == @http.Get && path == "/api/v1/health" {
    send_json(conn, 200, {
      "ok": true,
      "engine": "cercis-moonbit-apps",
      "base_domain": state.config.base_domain,
      "storage": "sqlite3-cow",
      "scale_to_zero": true,
      "wasi_mode": "on-demand-process",
    })
    return
  }

  // Caddy on-demand TLS check (`/api/v1/tls-ask?domain=...`).
  if meth == @http.Get && path == "/api/v1/tls-ask" {
    let domain = query_param(query, "domain").unwrap_or("")
    let _ = @core.classify_host(
      domain,
      state.config.base_domain,
      state.config.console_hosts,
    )
    send_json(conn, 200, { "ok": true })
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/register" {
    let body = read_json_body(conn)
    if state.store.user_count() > 0 && !state.config.allow_open_registration {
      raise @core.CercisError::forbidden("open registration is disabled")
    }
    let username = json_str(body, "username").unwrap_or("")
    let email = json_str(body, "email").unwrap_or("")
    let password = json_str(body, "password").unwrap_or("")
    let phash = @core.hash_password(password)
    let user = state.store.create_user(username, email, phash)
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
    send_json(
      conn,
      201,
      { "ok": true, "user": user.to_public_json(), "session_token": sess_tok },
      cookies=[cookie],
    )
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/login" {
    let body = read_json_body(conn)
    let username = json_str(body, "username").unwrap_or("")
    let password = json_str(body, "password").unwrap_or("")
    let user = match state.store.get_user_by_username(username) {
      Some(u) if !u.disabled && @core.verify_password(password, u.password_hash) =>
        u
      _ => raise @core.CercisError::unauthorized("invalid username or password")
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
    send_json(
      conn,
      200,
      { "ok": true, "user": user.to_public_json(), "session_token": sess_tok },
      cookies=[cookie],
    )
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/logout" {
    match extract_cookie(req.headers, "cercis_session") {
      Some(s) => state.store.delete_web_session(state.sealer.hash_api_token(s))
      None => ()
    }
    send_json(conn, 200, { "ok": true })
    return
  }

  if meth == @http.Get && path == "/api/v1/auth/me" {
    let bootstrap_needed = state.store.user_count() == 0
    let authed_opt : @core.UserRecord? = Some(
      authenticate_platform_user(state, req.headers),
    ) catch {
      _ => None
    }
    match authed_opt {
      Some(u) =>
        send_json(conn, 200, {
          "ok": true,
          "bootstrap_needed": bootstrap_needed,
          "authenticated": true,
          "user": u.to_public_json(),
        })
      None =>
        send_json(conn, 200, {
          "ok": true,
          "bootstrap_needed": bootstrap_needed,
          "authenticated": false,
          "user": Json::null(),
        })
    }
    return
  }

  // CLI Device Auth flow (`cercis login`)
  if meth == @http.Post && path == "/api/v1/auth/cli-device/start" {
    let body = read_json_body(conn)
    let label = json_str(body, "client_label").unwrap_or("cercis-cli")
    let cb = json_str(body, "callback_url")
    let (dev_code, user_code) = @core.generate_cli_device_codes()
    let exp = @core.now_ms() + 600000L
    state.store.create_cli_device(dev_code, user_code, label, cb, exp)
    send_json(conn, 201, {
      "ok": true,
      "device_code": dev_code,
      "user_code": user_code,
      "authorize_url": "\{state.format_url(None)}/#/cli-auth?code=\{user_code}",
    })
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/cli-device/approve" {
    let user = authenticate_platform_user(state, req.headers)
    let body = read_json_body(conn)
    let code = json_str(body, "user_code").unwrap_or("")
    let (pat, prefix) = @core.generate_api_token()
    let _ = state.store.create_api_token(
      user.id,
      "cli-device",
      prefix,
      state.sealer.hash_api_token(pat),
    )
    let sealed_pat = state.sealer.seal(pat)
    let _ = state.store.approve_cli_device(
      code,
      user.id,
      user.username,
      sealed_pat,
    )
    send_json(conn, 200, { "ok": true })
    return
  }

  if meth == @http.Post && path == "/api/v1/auth/cli-device/poll" {
    let body = read_json_body(conn)
    let dev_code = json_str(body, "device_code").unwrap_or("")
    match state.store.poll_cli_device(dev_code) {
      Some(s) if s.status == "approved" => {
        let raw_tok = match s.issued_token {
          Some(enc) => state.sealer.open(enc) catch { _ => "" }
          None => ""
        }
        send_json(conn, 200, {
          "ok": true,
          "status": "approved",
          "token": raw_tok,
          "username": s.approved_username.unwrap_or(""),
        })
      }
      Some(s) => send_json(conn, 200, { "ok": true, "status": s.status })
      None => raise @core.CercisError::not_found("unknown device_code")
    }
    return
  }

  if meth == @http.Post && path == "/api/v1/tokens" {
    let user = authenticate_platform_user(state, req.headers)
    let body = read_json_body(conn)
    let name = json_str(body, "name").unwrap_or("cli")
    let (tok, prefix) = @core.generate_api_token()
    let id = state.store.create_api_token(
      user.id,
      name,
      prefix,
      state.sealer.hash_api_token(tok),
    )
    send_json(conn, 201, {
      "ok": true,
      "id": id,
      "token": tok,
      "prefix": prefix,
    })
    return
  }

  if meth == @http.Get && path == "/api/v1/errors" {
    let _ = authenticate_platform_user(state, req.headers)
    let errs = state.store.list_error_logs(
      None,
      query_param(query, "request_id"),
      30,
    )
    send_json(conn, 200, {
      "ok": true,
      "errors": Json::array(errs.map(fn(e) { e.to_json_value() })),
    })
    return
  }

  if path == "/api/v1/apps" {
    let user = authenticate_platform_user(state, req.headers)
    if meth == @http.Get {
      let apps = state.store.list_apps()
      send_json(conn, 200, {
        "ok": true,
        "apps": Json::array(apps.map(fn(a) { serialize_app(state, a) })),
      })
      return
    }
    if meth == @http.Post {
      let body = read_json_body(conn)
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
      state.db_mgr.ensure_app_db(prod_db)
      let app = state.store.create_app(
        slug,
        name,
        user.id,
        prod_db,
        api_prefix,
        auth_mode,
        allow_signup,
        protect_api,
      )
      send_json(conn, 201, {
        "ok": true,
        "app": serialize_app(state, app),
        "db_engine": "sqlite3-cow",
      })
      return
    }
  }

  if path.has_prefix("/api/v1/apps/") {
    let user = authenticate_platform_user(state, req.headers)
    let rest = path.clamped_view(start=13, end=path.length()).to_owned()
    let segs : Array[String] = rest
      .split("/")
      .map(fn(v) { v.to_owned() })
      .filter(fn(s) { !s.is_empty() })
      .collect()
    if segs.is_empty() {
      raise @core.CercisError::not_found("missing app slug")
    }
    let slug = segs[0]
    let app = match state.store.get_app_by_slug(slug) {
      Some(a) => a
      None => raise @core.CercisError::not_found("app '\{slug}' not found")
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
            conn, 200, "<!doctype html><html><body><h2>Cercis MoonBit Apps Control Plane</h2><p>API ready at <code>/api/v1/health</code>.</p></body></html>",
          )
      }
    }
    None =>
      send_html(
        conn, 200, "<!doctype html><html><body><h2>Cercis MoonBit Apps Control Plane</h2><p>API ready at <code>/api/v1/health</code>.</p></body></html>",
      )
  }
}

///|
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
  if n == 1 {
    if meth == @http.Get {
      let revs = state.store.list_revisions(app.id)
      send_json(conn, 200, {
        "ok": true,
        "app": serialize_app(state, app),
        "revisions": Json::array(revs.map(fn(r) { serialize_rev(state, r) })),
      })
      return
    }
    if meth == @http.Patch {
      let body = read_json_body(conn)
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
      send_json(conn, 200, { "ok": true })
      return
    }
    if meth == @http.Delete {
      state.store.delete_app(app.id)
      send_json(conn, 200, { "ok": true })
      return
    }
  }

  if n == 2 && segs[1] == "revisions" {
    if meth == @http.Get {
      let revs = state.store.list_revisions(app.id)
      send_json(conn, 200, {
        "ok": true,
        "revisions": Json::array(revs.map(fn(r) { serialize_rev(state, r) })),
      })
      return
    }
    if meth == @http.Post {
      let body = read_json_body(conn)
      let seq = state.store.next_revision_seq(app.id)
      let summary = json_str(body, "summary").unwrap_or("snapshot r\{seq}")
      let allow_destructive = json_bool(body, "allow_destructive").unwrap_or(
        false,
      )
      let promote = json_bool(body, "promote").unwrap_or(false)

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
            fe_sha = Some(state.blobs.put_frontend_files(files))
          }
        }
        _ =>
          match json_str(body, "index_html") {
            Some(html) =>
              fe_sha = Some(
                state.blobs.put_frontend_files([
                  ("index.html", @core.utf8_bytes(html)),
                ]),
              )
            None => ()
          }
      }

      let mut wasm_sha : String? = None
      match json_str(body, "wasm_b64") {
        Some(b64) if !b64.is_empty() =>
          wasm_sha = Some(state.blobs.put_wasm(@lib.base64_decode(b64)))
        _ => ()
      }

      let preview_db = state.db_mgr.preview_db_path(app.slug, seq)
      let clone_mode = state.db_mgr.fork_db_cow(app.prod_db_path, preview_db)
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
      let (applied, skipped) = @storage.apply_sql_migrations(
        preview_db, migs, allow_destructive,
      )

      match body.get("schedules") {
        Some(Array(arr)) if !arr.is_empty() =>
          state.store.update_app_schedules_json(
            app.id,
            Json::array(arr).stringify(),
          )
        _ => ()
      }

      let exp_ms : Int64? = Some(@core.now_ms() + 72L * 3600L * 1000L)
      let rev = state.store.insert_revision(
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
      )

      if promote {
        let _ = state.db_mgr.create_snapshot(app.slug, "pre_promote_r\{seq}")
        let _ = @storage.apply_sql_migrations(
          app.prod_db_path,
          migs,
          allow_destructive,
        )
        state.store.set_active_revision(app.id, seq)
      }

      send_json(conn, 201, {
        "ok": true,
        "promoted": promote,
        "active_url": state.format_url(Some(app.slug)),
        "migrations_applied": Json::array(
          applied.map(fn(s) { Json::string(s) }),
        ),
        "migrations_skipped": Json::array(
          skipped.map(fn(s) { Json::string(s) }),
        ),
        "revision": serialize_rev(state, rev),
      })
      return
    }
  }

  if n == 2 && segs[1] == "promote" && meth == @http.Post {
    let body = read_json_body(conn)
    let seq = json_int(body, "revision_seq").unwrap_or(0)
    match state.store.get_revision(app.id, seq) {
      None => raise @core.CercisError::not_found("revision r\{seq} not found")
      Some(_) => ()
    }
    let _ = state.db_mgr.create_snapshot(app.slug, "pre_promote_r\{seq}")
    state.store.set_active_revision(app.id, seq)
    send_json(conn, 200, {
      "ok": true,
      "active_revision_seq": seq,
      "active_url": state.format_url(Some(app.slug)),
    })
    return
  }

  if n == 2 && segs[1] == "rollback" && meth == @http.Post {
    let revs = state.store.list_revisions(app.id)
    let mut prev_seq : Int32? = None
    for r in revs {
      if r.status == "archived" {
        prev_seq = Some(r.seq)
        break
      }
    }
    match prev_seq {
      Some(seq) => {
        state.store.set_active_revision(app.id, seq)
        send_json(conn, 200, { "ok": true, "active_revision_seq": seq })
      }
      None =>
        raise @core.CercisError::bad_request(
          "no archived revision to roll back to",
        )
    }
    return
  }

  if n >= 3 && segs[1] == "revisions" {
    if segs[2] == "prune" && meth == @http.Post {
      let body = read_json_body(conn)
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
        @fs.remove(r.db_path, allow_missing=true)
        state.store.delete_revision(app.id, r.seq)
        pruned = pruned + 1
      }
      send_json(conn, 200, { "ok": true, "pruned_count": pruned })
      return
    }
    let seq = parse_int_or_zero(segs[2])
    if n == 3 && meth == @http.Delete {
      match state.store.get_revision(app.id, seq) {
        Some(r) if r.status != "active" => {
          @fs.remove(r.db_path, allow_missing=true)
          state.store.delete_revision(app.id, seq)
          send_json(conn, 200, { "ok": true })
        }
        _ =>
          raise @core.CercisError::bad_request(
            "cannot delete active or missing revision",
          )
      }
      return
    }
    if n == 4 && segs[3] == "verify" && meth == @http.Post {
      let body = read_json_body(conn)
      let sum = json_str(body, "summary").unwrap_or("verified")
      state.store.mark_revision_verified(app.id, seq, sum)
      send_json(conn, 200, { "ok": true })
      return
    }
    if n == 4 && segs[3] == "pin" && meth == @http.Post {
      let body = read_json_body(conn)
      let pinned = json_bool(body, "pinned").unwrap_or(true)
      state.store.pin_revision(app.id, seq, pinned)
      send_json(conn, 200, { "ok": true })
      return
    }
  }

  if n == 2 && segs[1] == "logs" && meth == @http.Get {
    let logs = state.store.list_runtime_logs(
      app.slug,
      query_param(query, "request_id"),
      30,
    )
    send_json(conn, 200, {
      "ok": true,
      "logs": Json::array(logs.map(fn(l) { l.to_json_value() })),
    })
    return
  }
  if n == 2 && segs[1] == "errors" && meth == @http.Get {
    let errs = state.store.list_error_logs(
      Some(app.slug),
      query_param(query, "request_id"),
      30,
    )
    send_json(conn, 200, {
      "ok": true,
      "errors": Json::array(errs.map(fn(e) { e.to_json_value() })),
    })
    return
  }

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
      let tbls = @storage.list_app_tables(target_db)
      let arr : Array[Json] = tbls.map(fn(pair) {
        let (tn, cnt) = pair
        ({ "name": tn, "rows": cnt } : Json)
      })
      send_json(conn, 200, {
        "ok": true,
        "db_path": target_db,
        "tables": Json::array(arr),
      })
      return
    }
    if segs[2] == "query" && meth == @http.Post {
      let body = read_json_body(conn)
      let sql = json_str(body, "query").unwrap_or("")
      let allow_write = json_bool(body, "allow_write").unwrap_or(false)
      let rows = @storage.query_app_sql(target_db, sql, allow_write)
      send_json(conn, 200, {
        "ok": true,
        "read_only": !allow_write,
        "rows": Json::array(rows),
      })
      return
    }
    if segs[2] == "snapshots" {
      if meth == @http.Get {
        let snaps = state.db_mgr.list_snapshots(app.slug)
        send_json(conn, 200, { "ok": true, "snapshots": Json::array(snaps) })
        return
      }
      if meth == @http.Post {
        let body = read_json_body(conn)
        let label = json_str(body, "label").unwrap_or("manual")
        let (snap_name, mode) = state.db_mgr.create_snapshot(app.slug, label)
        send_json(conn, 201, {
          "ok": true,
          "snapshot_name": snap_name,
          "clone_mode": mode,
        })
        return
      }
    }
    if segs[2] == "restore" && meth == @http.Post {
      let body = read_json_body(conn)
      let snap = json_str(body, "snapshot_name").unwrap_or("")
      let safety = state.db_mgr.restore_snapshot(app.slug, snap)
      send_json(conn, 200, {
        "ok": true,
        "restored_from": snap,
        "safety_backup_snapshot": safety,
      })
      return
    }
  }

  if n == 2 && segs[1] == "auth-users" {
    if meth == @http.Get {
      let users = @storage.app_auth_list_users(app.prod_db_path)
      send_json(conn, 200, {
        "ok": true,
        "users": Json::array(users.map(fn(u) { u.to_json_value() })),
      })
      return
    }
    if meth == @http.Post {
      let body = read_json_body(conn)
      let uname = json_str(body, "username").unwrap_or("")
      let email = json_str(body, "email").unwrap_or("")
      let pw = json_str(body, "password").unwrap_or("")
      let role = json_str(body, "role").unwrap_or("member")
      let ph = @core.hash_password(pw)
      let eu = @storage.app_auth_create_user(
        app.prod_db_path,
        uname,
        email,
        ph,
        role,
      )
      send_json(conn, 201, { "ok": true, "user": eu.to_json_value() })
      return
    }
  }

  if n == 2 && segs[1] == "schedules" {
    if meth == @http.Get {
      let scheds : Json = @json.parse(app.schedules_json) catch {
        _ => Json::array([])
      }
      send_json(conn, 200, { "ok": true, "slug": app.slug, "schedules": scheds })
      return
    }
    if meth == @http.Put {
      let body = read_json_body(conn)
      match body.get("schedules") {
        Some(Array(arr)) => {
          state.store.update_app_schedules_json(
            app.id,
            Json::array(arr).stringify(),
          )
          send_json(conn, 200, { "ok": true, "schedules": Json::array(arr) })
        }
        _ => raise @core.CercisError::bad_request("missing 'schedules' array")
      }
      return
    }
  }

  if n == 4 && segs[1] == "schedules" && segs[3] == "run" && meth == @http.Post {
    let sched_name = segs[2]
    let target_seq = match query_param(query, "revision") {
      Some(rs) => parse_int_or_zero(rs)
      None => app.active_revision_seq.unwrap_or(0)
    }
    let rev = match state.store.get_revision(app.id, target_seq) {
      Some(r) => r
      None =>
        raise @core.CercisError::not_found(
          "no active or preview revision found to run schedule '\{sched_name}'",
        )
    }
    let wsha = match rev.wasm_sha256 {
      Some(w) => w
      None =>
        raise @core.CercisError::bad_request(
          "revision r\{rev.seq} has no WASI backend",
        )
    }
    let rid = @core.generate_request_id(prefix="cron")
    let is_prod = query_param(query, "revision") is None
    let db_path = if is_prod { app.prod_db_path } else { rev.db_path }
    let out = @runtime.invoke_wasi({
      app_slug: app.slug,
      revision_seq: rev.seq,
      is_production: is_prod,
      wasm_path: state.blobs.wasm_path(wsha),
      db_path,
      http_method: "POST",
      path: "/_cercis/cron/\{sched_name}",
      request_id: rid,
      user_id: Some("system"),
      user_name: Some("cercis-cron"),
      user_role: Some("system"),
      cron_name: Some(sched_name),
      body: "",
      extra_env: Map([]),
    })
    send_json(conn, 200, {
      "ok": out.status < 400,
      "schedule": sched_name,
      "revision_seq": rev.seq,
      "request_id": rid,
      "status": out.status,
      "duration_ms": out.duration_ms,
    })
    return
  }

  raise @core.CercisError::not_found("unknown control-plane endpoint")
}

///|
async fn handle_tenant(
  state : ServerState,
  slug : String,
  preview_seq : Int32?,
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
        return
      }
      raise @core.CercisError::not_found("app '\{slug}' not found")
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
            return
          }
          raise @core.CercisError::not_found("no active revision for '\{slug}'")
        }
      }
  }

  let rev = match state.store.get_revision(app.id, target_seq) {
    Some(r) => r
    None =>
      raise @core.CercisError::not_found("revision r\{target_seq} not found")
  }

  let db_path = if is_prod { app.prod_db_path } else { rev.db_path }

  if path.has_prefix("/_cercis/cron/") {
    raise @core.CercisError::forbidden(
      "/_cercis/cron/* is reserved for internal Cercis scheduled triggers",
    )
  }

  if meth == @http.Post && path == "/_cercis/telemetry/error" {
    try {
      let b = read_json_body(conn)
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
    } catch {
      _ => ()
    }
    send_json(conn, 200, { "ok": true, "request_id": req_id })
    return
  }

  if path.has_prefix("/_cercis/auth/") {
    handle_app_auth(state, app, db_path, meth, path, req.headers, conn)
    return
  }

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
      raise @core.CercisError::unauthorized(
        "missing or invalid app bearer token",
      )
    }
    match rev.wasm_sha256 {
      Some(wsha) => {
        let raw_body = @utf8.decode_lossy(conn.read_all()) catch { _ => "" }
        let out = @runtime.invoke_wasi({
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
        }) catch {
          e => {
            state.store.push_error_log({
              timestamp_ms: @core.now_ms(),
              request_id: req_id,
              app_slug: app.slug,
              revision_seq: rev.seq,
              source: "wasi_trap",
              http_method: meth.to_string(),
              path,
              status: e.http_status(),
              message: e.message(),
            })
            send_error(conn, e)
            return
          }
        }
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
      None =>
        raise @core.CercisError::not_found(
          "no WASI backend deployed on r\{rev.seq}",
        )
    }
    return
  }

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
        None => raise @core.CercisError::not_found("asset not found")
      }
    None => raise @core.CercisError::not_found("no frontend deployed")
  }
}

///|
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
      raise @core.CercisError::forbidden("signup is disabled")
    }
    let body = read_json_body(conn)
    let uname = json_str(body, "username").unwrap_or("")
    let email = json_str(body, "email").unwrap_or("")
    let pw = json_str(body, "password").unwrap_or("")
    let ph = @core.hash_password(pw)
    let u = @storage.app_auth_create_user(db_path, uname, email, ph, "member")
    let tok = @core.generate_app_user_token()
    @storage.app_auth_create_session(
      db_path,
      state.sealer.hash_app_user_token(app.id, tok),
      u.id,
      30L * 86400L * 1000L,
    )
    send_json(conn, 201, { "ok": true, "token": tok, "user": u.to_json_value() })
    return
  }
  if meth == @http.Post && path == "/_cercis/auth/login" {
    let body = read_json_body(conn)
    let uname = json_str(body, "username").unwrap_or("")
    let pw = json_str(body, "password").unwrap_or("")
    let u = @storage.app_auth_authenticate(db_path, uname, pw)
    let tok = @core.generate_app_user_token()
    @storage.app_auth_create_session(
      db_path,
      state.sealer.hash_app_user_token(app.id, tok),
      u.id,
      30L * 86400L * 1000L,
    )
    send_json(conn, 200, { "ok": true, "token": tok, "user": u.to_json_value() })
    return
  }
  if meth == @http.Get && path == "/_cercis/auth/me" {
    let tok = match extract_bearer(headers) {
      Some(t) => t
      None => raise @core.CercisError::unauthorized("missing token")
    }
    let hmac = state.sealer.hash_app_user_token(app.id, tok)
    match @storage.app_auth_verify_session(db_path, hmac) {
      Some(u) => send_json(conn, 200, { "ok": true, "user": u.to_json_value() })
      None => raise @core.CercisError::unauthorized("invalid session")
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
    send_json(conn, 200, { "ok": true })
    return
  }
  if meth == @http.Post && path == "/_cercis/auth/change-password" {
    let tok = match extract_bearer(headers) {
      Some(t) => t
      None => raise @core.CercisError::unauthorized("missing token")
    }
    let u = match
      @storage.app_auth_verify_session(
        db_path,
        state.sealer.hash_app_user_token(app.id, tok),
      ) {
      Some(u) => u
      None => raise @core.CercisError::unauthorized("invalid session")
    }
    let body = read_json_body(conn)
    let cur_pw = json_str(body, "current_password").unwrap_or("")
    let new_pw = json_str(body, "new_password").unwrap_or("")
    let _ = @storage.app_auth_authenticate(db_path, u.username, cur_pw)
    let h = @core.hash_password(new_pw)
    @storage.app_auth_update_password(db_path, u.id, h)
    send_json(conn, 200, { "ok": true })
    return
  }
  raise @core.CercisError::not_found("unknown app auth endpoint")
}

///|
/// Execute only due enabled production schedules (honoring `every_secs`, min 30s)
/// and return an adaptive sleep duration in ms (60s when idle with no enabled schedules).
async fn run_due_schedules(state : ServerState) -> Int32 {
  let now = @core.now_ms()
  let apps = state.store.list_apps()
  let mut has_enabled = false
  let mut min_wait_ms : Int64 = 60000L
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
              has_enabled = true
              let name = json_str(sm, "name").unwrap_or("job")
              let every_secs = match json_int(sm, "every_secs") {
                Some(v) if v >= 30 => v
                _ => 3600
              }
              let interval_ms = every_secs.to_int64() * 1000L
              let key = "\{app.slug}:\{name}"
              let due = match state.schedule_last_runs.get(key) {
                None => true
                Some(last) => {
                  let elapsed = now - last
                  if elapsed >= interval_ms {
                    true
                  } else {
                    let rem = interval_ms - elapsed
                    if rem < min_wait_ms {
                      min_wait_ms = rem
                    }
                    false
                  }
                }
              }
              if !due {
                continue
              }
              state.schedule_last_runs[key] = now
              if interval_ms < min_wait_ms {
                min_wait_ms = interval_ms
              }
              let spath = json_str(sm, "path").unwrap_or(
                "/_cercis/cron/\{name}",
              )
              let smeth = json_str(sm, "method").unwrap_or("POST")
              let rid = @core.generate_request_id(prefix="cron")
              try {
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
              } catch {
                _ => ()
              }
            }
            _ => ()
          }
        }
      _ => ()
    }
  }
  if !has_enabled {
    60000
  } else if min_wait_ms < 5000L {
    5000
  } else if min_wait_ms > 60000L {
    60000
  } else {
    min_wait_ms.to_int()
  }
}
