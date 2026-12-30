///|
/// `cercis` — MoonBit native CLI for `cercis-moonbit-apps`.
/// Covers browser device login, account bootstrap, project scaffolding, full-stack
/// snapshot deployment, SQLite CoW inspection/snapshots/restore, cron sync, logs/errors,
/// and live `doctor` checks.

///|
fn opt_val(m : @argparse.Matches, key : String, fallback : String) -> String {
  match m.values.get(key) {
    Some(arr) if !arr.is_empty() => arr[0]
    _ => fallback
  }
}

///|
fn parse_uint(s : String, fallback : Int32) -> Int32 {
  if s.is_empty() {
    return fallback
  }
  let mut acc = 0
  for c in s {
    if c < '0' || c > '9' {
      return fallback
    }
    acc = acc * 10 + (c.to_int() - '0'.to_int())
  }
  acc
}

///|
fn ci(name : String) -> @http.CaseInsensitiveString {
  @http.CaseInsensitiveString(name)
}

///|
fn auth_headers(token : String) -> Map[@http.CaseInsensitiveString, String] {
  if token.is_empty() {
    Map([])
  } else {
    Map([(ci("authorization"), "Bearer \{token}")])
  }
}

///|
fn creds_path() -> String {
  let home = @env.get_env_var("HOME").unwrap_or(".")
  "\{home}/.config/cercis-moonbit/credentials.json"
}

///|
async fn load_saved_creds() -> (String, String) {
  let text = @fs.read_text(creds_path()) catch {
    _ => return ("http://127.0.0.1:7900", "")
  }
  let parsed = @json.parse(text) catch {
    _ => return ("http://127.0.0.1:7900", "")
  }
  match parsed {
    { "server": String(srv), "token": String(tok), .. } => (srv, tok)
    _ => ("http://127.0.0.1:7900", "")
  }
}

///|
async fn save_creds(server : String, token : String) -> Unit {
  let home = @env.get_env_var("HOME").unwrap_or(".")
  let dir = "\{home}/.config/cercis-moonbit"
  try {
    @fs.mkdir(dir, recursive=true, allow_existing=true)
    let doc : Json = { "server": server, "token": token }
    @fs.write_text(
      "\{dir}/credentials.json",
      doc.stringify(indent=2),
      create_mode=@fs.CreateMode::CreateOrTruncate,
    )
  } catch {
    err => println("warning: could not save credentials: \{err}")
  }
}

///|
async fn run_shell(dir : String, cmd_str : String) -> Bool {
  println("running: \{cmd_str}")
  try {
    let r = @process.run("sh", ["-c", cmd_str], cwd=dir)
    r.exit_code == 0
  } catch {
    _ => false
  }
}

///|
async fn collect_files_b64(
  root : String,
  rel_prefix : String,
  out : Array[Json],
) -> Unit {
  let cur = if rel_prefix.is_empty() { root } else { "\{root}/\{rel_prefix}" }
  let entries = @fs.readdir(cur, sort=true) catch { _ => return }
  for name in entries {
    if name == ".DS_Store" {
      continue
    }
    let rel = if rel_prefix.is_empty() { name } else { "\{rel_prefix}/\{name}" }
    let full = "\{root}/\{rel}"
    let k = @fs.kind(full) catch { _ => continue }
    match k {
      @fs.FileKind::Directory => collect_files_b64(root, rel, out)
      @fs.FileKind::Regular =>
        try {
          let bytes = @fs.read_binary(full)
          let item : Json = {
            "path": rel,
            "content_b64": @lib.base64_encode(bytes),
          }
          out.push(item)
        } catch {
          _ => ()
        }
      _ => ()
    }
  }
}

///|
async fn collect_migrations_json(migs_dir : String) -> Array[Json] {
  let out : Array[Json] = []
  let entries = @fs.readdir(migs_dir, sort=true) catch { _ => return out }
  for name in entries {
    if name.has_suffix(".sql") {
      try {
        let src = @fs.read_text("\{migs_dir}/\{name}")
        let item : Json = { "name": name, "source": src }
        out.push(item)
      } catch {
        _ => ()
      }
    }
  }
  out
}

///|
async fn api_get_print(
  server_url : String,
  token : String,
  path : String,
) -> Unit {
  let (resp, body) = @http.get(
    "\{server_url}\{path}",
    headers=auth_headers(token),
  ) catch {
    err => {
      println("error: \{err}")
      @env.exit(1)
    }
  }
  let txt = body.text() catch { _ => "" }
  if resp.code >= 400 {
    println("error (\{resp.code}): \{txt}")
    @env.exit(1)
  }
  println(@json.parse(txt).stringify(indent=2)) catch {
    _ => println(txt)
  }
}

///|
async fn api_post_print(
  server_url : String,
  token : String,
  path : String,
  payload : Json,
) -> Unit {
  let (resp, body) = @http.post_json(
    "\{server_url}\{path}",
    payload,
    headers=auth_headers(token),
  ) catch {
    err => {
      println("error: \{err}")
      @env.exit(1)
    }
  }
  let txt = body.text() catch { _ => "" }
  if resp.code >= 400 {
    println("error (\{resp.code}): \{txt}")
    @env.exit(1)
  }
  println(@json.parse(txt).stringify(indent=2)) catch {
    _ => println(txt)
  }
}

///|
async fn main {
  let cli = @argparse.Command::Command(
    "cercis",
    about="MoonBit CLI for Cercis MoonBit Apps (Static Frontend + WASI + SQLite CoW DB)",
    version="0.1.0",
    subcommand_required=true,
    options=[
      @argparse.OptionArg::OptionArg(
        "server",
        long="server",
        global=true,
        about="Control-plane server URL (overrides saved credentials)",
      ),
      @argparse.OptionArg::OptionArg(
        "token",
        long="token",
        global=true,
        about="Explicit Bearer token",
      ),
    ],
    subcommands=[
      @argparse.Command::Command(
        "login",
        about="Start browser device-code login flow and store a Personal Access Token",
        options=[
          @argparse.OptionArg::OptionArg("label", long="label", default_values=[
            "moonbit-cli",
          ]),
        ],
      ),
      @argparse.Command::Command(
        "register",
        about="Register an account and save a Personal Access Token locally",
        options=[
          @argparse.OptionArg::OptionArg(
            "username",
            long="username",
            required=true,
          ),
          @argparse.OptionArg::OptionArg("email", long="email", default_values=[
            "dev@local",
          ]),
          @argparse.OptionArg::OptionArg(
            "password",
            long="password",
            required=true,
          ),
        ],
      ),
      @argparse.Command::Command(
        "whoami",
        about="Show current authenticated user",
      ),
      @argparse.Command::Command(
        "logout",
        about="Clear saved local credentials",
      ),
      @argparse.Command::Command(
        "init",
        about="Initialize a MoonBit full-stack project with cercis.json & SQL migration",
        options=[
          @argparse.OptionArg::OptionArg("dir", long="dir", default_values=["."]),
          @argparse.OptionArg::OptionArg("slug", long="slug", default_values=[
            "my-app",
          ]),
        ],
      ),
      @argparse.Command::Command(
        "apps",
        about="List all applications on the server",
      ),
      @argparse.Command::Command(
        "revisions",
        about="List snapshot revisions for an application",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
      ),
      @argparse.Command::Command(
        "deploy",
        about="Build, package, and deploy a full-stack snapshot revision (SQLite CoW preview)",
        options=[
          @argparse.OptionArg::OptionArg("dir", long="dir", default_values=["."]),
          @argparse.OptionArg::OptionArg("summary", long="summary", default_values=[
            "",
          ]),
        ],
        flags=[
          @argparse.FlagArg::FlagArg(
            "promote",
            long="promote",
            about="Promote immediately",
          ),
          @argparse.FlagArg::FlagArg(
            "create-if-missing",
            long="create-if-missing",
            about="Auto-create app",
          ),
          @argparse.FlagArg::FlagArg(
            "skip-build",
            long="skip-build",
            about="Skip build commands",
          ),
        ],
      ),
      @argparse.Command::Command(
        "promote",
        about="Promote a preview revision to production",
        positionals=[
          @argparse.PositionArg::PositionArg("slug"),
          @argparse.PositionArg::PositionArg("revision"),
        ],
      ),
      @argparse.Command::Command(
        "rollback",
        about="Roll back an application to its previous archived revision",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
      ),
      @argparse.Command::Command(
        "prune",
        about="Delete old unpinned preview/archived revisions and reclaim CoW SQLite DBs",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
        options=[
          @argparse.OptionArg::OptionArg("keep", long="keep", default_values=[
            "3",
          ]),
        ],
      ),
      @argparse.Command::Command(
        "db-tables",
        about="List SQLite user tables and row counts for an application",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
      ),
      @argparse.Command::Command(
        "db-query",
        about="Run a SQL query against an app's SQLite DB (read-only unless --write)",
        positionals=[
          @argparse.PositionArg::PositionArg("slug"),
          @argparse.PositionArg::PositionArg("sql"),
        ],
        flags=[
          @argparse.FlagArg::FlagArg(
            "write",
            long="write",
            about="Allow mutating SQL",
          ),
        ],
      ),
      @argparse.Command::Command(
        "db-snapshots",
        about="List CoW SQLite snapshots for an application",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
      ),
      @argparse.Command::Command(
        "db-snapshot-create",
        about="Create an instant CoW snapshot of an application's production SQLite DB",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
        options=[
          @argparse.OptionArg::OptionArg("label", long="label", default_values=[
            "manual",
          ]),
        ],
      ),
      @argparse.Command::Command(
        "db-restore",
        about="Restore an application's production SQLite DB from a CoW snapshot",
        positionals=[
          @argparse.PositionArg::PositionArg("slug"),
          @argparse.PositionArg::PositionArg("snapshot"),
        ],
      ),
      @argparse.Command::Command(
        "cron-list",
        about="List scheduled WASI tasks configured on an application",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
      ),
      @argparse.Command::Command(
        "cron-run",
        about="Manually trigger a scheduled WASI task immediately",
        positionals=[
          @argparse.PositionArg::PositionArg("slug"),
          @argparse.PositionArg::PositionArg("name"),
        ],
      ),
      @argparse.Command::Command(
        "logs",
        about="Fetch recent WASI HTTP runtime logs for an application",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
      ),
      @argparse.Command::Command(
        "errors",
        about="Fetch aggregated WASI & frontend JS error logs",
        positionals=[
          @argparse.PositionArg::PositionArg("slug", default_values=[""]),
        ],
      ),
      @argparse.Command::Command(
        "doctor",
        about="Run live health & database diagnostic on an application",
        positionals=[@argparse.PositionArg::PositionArg("slug")],
      ),
      @argparse.Command::Command(
        "docs",
        about="Print built-in compact developer & AI Agent contract",
      ),
    ],
  )

  let raw_args = @env.args()
  let argv = if raw_args.length() > 1 { raw_args[1:] } else { [][:] }
  let matches = match cli.parse_outcome(argv~, env=@env.get_env_vars()) {
    @argparse.Parsed(m) => m
    @argparse.Help(text) => {
      println(text)
      return
    }
    @argparse.Version(text) => {
      println(text)
      return
    }
    @argparse.Failed(err) => {
      println("error: \{err}")
      @env.exit(2)
    }
  }

  let (saved_srv, saved_tok) = load_saved_creds()
  let server_url = opt_val(matches, "server", saved_srv)
  let token = opt_val(matches, "token", saved_tok)

  match matches.subcommand {
    Some(("docs", _)) =>
      println(
        "# Cercis MoonBit Apps Compact Contract\n\n" +
        "1. `cercis init --dir . --slug my-app` -> generates `cercis.json` + `migrations/001_init.sql`.\n" +
        "2. `cercis deploy --dir . --create-if-missing` -> builds frontend & MoonBit WASI `.wasm`, forks SQLite DB via CoW (`reflink`/`copy`), applies checksummed `.sql` migrations.\n" +
        "3. `cercis promote <slug> <rev>` | `cercis rollback <slug>` | `cercis prune <slug> --keep 3`.\n" +
        "4. `cercis db-tables|db-query|db-snapshots|db-snapshot-create|db-restore <slug>`.\n" +
        "5. `cercis logs <slug>` | `cercis errors [slug]` | `cercis doctor <slug>`.\n" +
        "6. Per-app isolated auth lives at `/_cercis/auth/{register,login,logout,me,change-password,ui}`.",
      )
    Some(("login", sub)) => {
      let label = opt_val(sub, "label", "moonbit-cli")
      let (resp, body) = @http.post_json(
        "\{server_url}/api/v1/auth/cli-device/start",
        { "client_label": label },
      ) catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
      let txt = body.text() catch { _ => "" }
      if resp.code >= 400 {
        println("error (\{resp.code}): \{txt}")
        @env.exit(1)
      }
      let doc = @json.parse(txt) catch { _ => Json::null() }
      let (dev_code, user_code, auth_url) = match doc {
        {
          "device_code": String(d),
          "user_code": String(u),
          "authorize_url": String(a),
          ..
        } => (d, u, a)
        _ => {
          println("error: malformed device start response")
          @env.exit(1)
        }
      }
      println("Approve Cercis CLI login in your browser:")
      println("  Code: \{user_code}")
      println("  URL:  \{auth_url}")
      for i = 0; i < 120; i = i + 1 {
        @async.sleep(1500)
        let (_, pbody) = @http.post_json(
          "\{server_url}/api/v1/auth/cli-device/poll",
          { "device_code": dev_code },
        ) catch {
          _ => continue
        }
        let ptxt = pbody.text() catch { _ => "" }
        let pdoc = @json.parse(ptxt) catch { _ => continue }
        match pdoc {
          { "status": String("approved"), "token": String(tok), .. } => {
            save_creds(server_url, tok)
            println("logged in to \{server_url}")
            return
          }
          _ => ()
        }
      }
      println("error: timed out waiting for browser authorization")
      @env.exit(1)
    }
    Some(("logout", _)) => {
      save_creds(server_url, "")
      println("cleared saved token for \{server_url}")
    }
    Some(("register", sub)) => {
      let username = opt_val(sub, "username", "")
      let email = opt_val(sub, "email", "dev@local")
      let password = opt_val(sub, "password", "")
      let (resp, body) = @http.post_json("\{server_url}/api/v1/auth/register", {
        "username": username,
        "email": email,
        "password": password,
      }) catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
      let txt = body.text() catch { _ => "" }
      if resp.code >= 400 {
        println("error (\{resp.code}): \{txt}")
        @env.exit(1)
      }
      let doc = @json.parse(txt) catch { _ => Json::null() }
      let sess_tok = match doc {
        { "session_token": String(s), .. } => s
        _ => ""
      }
      let (presp, pbody) = @http.post_json(
        "\{server_url}/api/v1/tokens",
        { "name": "cercis-moonbit-cli" },
        headers=auth_headers(sess_tok),
      ) catch {
        _ => {
          save_creds(server_url, sess_tok)
          println("registered '\{username}' on \{server_url}")
          return
        }
      }
      let ptxt = pbody.text() catch { _ => "" }
      let pat = if presp.code < 400 {
        match (@json.parse(ptxt) catch { _ => Json::null() }) {
          { "token": String(s), .. } => s
          _ => sess_tok
        }
      } else {
        sess_tok
      }
      save_creds(server_url, pat)
      println("registered '\{username}' and saved token for \{server_url}")
    }
    Some(("whoami", _)) => api_get_print(server_url, token, "/api/v1/auth/me")
    Some(("apps", _)) => api_get_print(server_url, token, "/api/v1/apps")
    Some(("revisions", sub)) => {
      let slug = opt_val(sub, "slug", "")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}/revisions")
    }
    Some(("init", sub)) => {
      let dir = opt_val(sub, "dir", ".")
      let slug = opt_val(sub, "slug", "my-app")
      let manifest : @core.CercisManifest = {
        slug,
        name: slug,
        api_prefix: "/api/",
        frontend_cmd: None,
        frontend_dir: "dist",
        wasm_cmd: None,
        wasm_file: None,
        migrations_dir: "migrations",
        local_test_cmd: None,
        health_path: "/api/health",
        expect_status: 200,
        auth_mode: @core.CercisUsers,
        auth_allow_signup: true,
        auth_protect_api: @core.Optional,
        schedules: [],
      }
      try {
        @fs.mkdir("\{dir}/migrations", recursive=true, allow_existing=true)
        @fs.mkdir("\{dir}/dist", recursive=true, allow_existing=true)
        @fs.write_text(
          "\{dir}/cercis.json",
          manifest.to_json_string(),
          create_mode=@fs.CreateMode::CreateOrTruncate,
        )
        @fs.write_text(
          "\{dir}/migrations/001_init.sql",
          "CREATE TABLE IF NOT EXISTS items (\n  id INTEGER PRIMARY KEY AUTOINCREMENT,\n  title TEXT NOT NULL,\n  created_at_ms INTEGER NOT NULL\n);\n",
          create_mode=@fs.CreateMode::CreateOrTruncate,
        )
        @fs.write_text(
          "\{dir}/dist/index.html",
          "<!doctype html><html lang=\"zh-CN\"><head><meta charset=\"utf-8\"/><title>\{slug}</title></head><body><h1>\{slug} · Cercis MoonBit App</h1></body></html>\n",
          create_mode=@fs.CreateMode::CreateOrTruncate,
        )
        println("initialized MoonBit Cercis project '\{slug}' in \{dir}")
      } catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
    }
    Some(("deploy", sub)) => {
      let dir = opt_val(sub, "dir", ".")
      let summary = opt_val(sub, "summary", "")
      let promote = sub.flags.get("promote").unwrap_or(false)
      let create_if_missing = sub.flags
        .get("create-if-missing")
        .unwrap_or(false)
      let skip_build = sub.flags.get("skip-build").unwrap_or(false)

      let raw = @fs.read_text("\{dir}/cercis.json") catch {
        err => {
          println("error: read \{dir}/cercis.json: \{err}")
          @env.exit(1)
        }
      }
      let manifest = @core.CercisManifest::parse_json(raw) catch {
        e => {
          println("error: \{e}")
          @env.exit(1)
        }
      }
      if !skip_build {
        match manifest.frontend_cmd {
          Some(c) =>
            if !run_shell(dir, c) {
              println("error: frontend build failed")
              @env.exit(1)
            }
          None => ()
        }
        match manifest.wasm_cmd {
          Some(c) =>
            if !run_shell(dir, c) {
              println("error: wasm build failed")
              @env.exit(1)
            }
          None => ()
        }
      }
      if create_if_missing {
        try {
          let _ = @http.post_json(
            "\{server_url}/api/v1/apps",
            {
              "slug": manifest.slug,
              "name": manifest.name,
              "api_prefix": manifest.api_prefix,
              "auth_mode": manifest.auth_mode.as_str(),
              "auth_allow_signup": manifest.auth_allow_signup,
              "auth_protect_api": manifest.auth_protect_api.as_str(),
            },
            headers=auth_headers(token),
          )
        } catch {
          _ => ()
        }
      }
      let fe_files : Array[Json] = []
      collect_files_b64("\{dir}/\{manifest.frontend_dir}", "", fe_files)
      let migs = collect_migrations_json("\{dir}/\{manifest.migrations_dir}")
      let mut wasm_b64_val : Json = Json::null()
      match manifest.wasm_file {
        Some(wf) =>
          try {
            let wb = @fs.read_binary("\{dir}/\{wf}")
            wasm_b64_val = Json::string(@lib.base64_encode(wb))
          } catch {
            _ => ()
          }
        None => ()
      }
      let scheds_json : Json = Json::array(
        manifest.schedules.map(fn(s) { s.to_json_value() }),
      )
      api_post_print(
        server_url,
        token,
        "/api/v1/apps/\{manifest.slug}/revisions",
        {
          "summary": summary,
          "promote": promote,
          "frontend_files": Json::array(fe_files),
          "migrations": Json::array(migs),
          "wasm_b64": wasm_b64_val,
          "schedules": scheds_json,
        },
      )
    }
    Some(("promote", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let rev_num = parse_uint(opt_val(sub, "revision", "1"), 1)
      api_post_print(server_url, token, "/api/v1/apps/\{slug}/promote", {
        "revision_seq": rev_num,
      })
    }
    Some(("rollback", sub)) => {
      let slug = opt_val(sub, "slug", "")
      api_post_print(server_url, token, "/api/v1/apps/\{slug}/rollback", {})
    }
    Some(("prune", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let keep = parse_uint(opt_val(sub, "keep", "3"), 3)
      api_post_print(
        server_url,
        token,
        "/api/v1/apps/\{slug}/revisions/prune",
        { "keep": keep },
      )
    }
    Some(("db-tables", sub)) => {
      let slug = opt_val(sub, "slug", "")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}/db/tables")
    }
    Some(("db-query", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let sql = opt_val(sub, "sql", "")
      let allow_write = sub.flags.get("write").unwrap_or(false)
      api_post_print(server_url, token, "/api/v1/apps/\{slug}/db/query", {
        "query": sql,
        "allow_write": allow_write,
      })
    }
    Some(("db-snapshots", sub)) => {
      let slug = opt_val(sub, "slug", "")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}/db/snapshots")
    }
    Some(("db-snapshot-create", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let label = opt_val(sub, "label", "manual")
      api_post_print(server_url, token, "/api/v1/apps/\{slug}/db/snapshots", {
        "label": label,
      })
    }
    Some(("db-restore", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let snap = opt_val(sub, "snapshot", "")
      api_post_print(server_url, token, "/api/v1/apps/\{slug}/db/restore", {
        "snapshot_name": snap,
      })
    }
    Some(("cron-list", sub)) => {
      let slug = opt_val(sub, "slug", "")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}/schedules")
    }
    Some(("cron-run", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let name = opt_val(sub, "name", "")
      api_post_print(
        server_url,
        token,
        "/api/v1/apps/\{slug}/schedules/\{name}/run",
        {},
      )
    }
    Some(("logs", sub)) => {
      let slug = opt_val(sub, "slug", "")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}/logs")
    }
    Some(("errors", sub)) => {
      let slug = opt_val(sub, "slug", "")
      if slug.is_empty() {
        api_get_print(server_url, token, "/api/v1/errors")
      } else {
        api_get_print(server_url, token, "/api/v1/apps/\{slug}/errors")
      }
    }
    Some(("doctor", sub)) => {
      let slug = opt_val(sub, "slug", "")
      println("=== Cercis Doctor: \{slug} ===")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}/db/tables")
      api_get_print(server_url, token, "/api/v1/apps/\{slug}/errors")
    }
    _ => println("run `cercis --help` for usage")
  }
}
