///|
/// `cercis` — MoonBit native CLI for `cercis-moonbit-apps`.
/// Supports register/whoami/init/app/deploy/promote/rollback/db/cron/doctor/docs.

fn opt_val(m : @argparse.Matches, key : String, fallback : String) -> String {
  match m.values.get(key) {
    Some(arr) if !arr.is_empty() => arr[0]
    _ => fallback
  }
}

fn ci(name : String) -> @http.CaseInsensitiveString {
  @http.CaseInsensitiveString(name)
}

fn auth_headers(token : String) -> Map[@http.CaseInsensitiveString, String] {
  if token.is_empty() {
    Map([])
  } else {
    Map([(ci("authorization"), "Bearer \{token}")])
  }
}

fn creds_path() -> String {
  let home = @env.get_env_var("HOME").unwrap_or(".")
  "\{home}/.config/cercis-moonbit/credentials.json"
}

async fn load_saved_creds() -> (String, String) {
  let p = creds_path()
  let text = try {
    @fs.read_text(p)
  } catch {
    _ => return ("http://127.0.0.1:7900", "")
  }
  let parsed = @json.parse(text) catch {
    _ => return ("http://127.0.0.1:7900", "")
  }
  match parsed {
    Object(m) => {
      let srv = match m.get("server") {
        Some(String(s)) => s
        _ => "http://127.0.0.1:7900"
      }
      let tok = match m.get("token") {
        Some(String(s)) => s
        _ => ""
      }
      (srv, tok)
    }
    _ => ("http://127.0.0.1:7900", "")
  }
}

async fn save_creds(server : String, token : String) -> Unit {
  let home = @env.get_env_var("HOME").unwrap_or(".")
  let dir = "\{home}/.config/cercis-moonbit"
  try {
    @fs.mkdir(dir, recursive=true, allow_existing=true)
    let doc = Json::object(
      Map([("server", Json::string(server)), ("token", Json::string(token))]),
    )
    @fs.write_text(
      "\{dir}/credentials.json",
      doc.stringify(indent=2),
      create_mode=@fs.CreateMode::CreateOrTruncate,
    )
  } catch {
    err => println("warning: could not save credentials: \{err}")
  }
}

async fn run_shell(dir : String, cmd_str : String) -> Bool {
  println("running: \{cmd_str}")
  try {
    let r = @process.run("sh", ["-c", cmd_str], cwd=dir)
    r.exit_code == 0
  } catch {
    _ => false
  }
}

async fn collect_files_b64(
  root : String,
  rel_prefix : String,
  out : Array[Json],
) -> Unit {
  let cur = if rel_prefix.is_empty() { root } else { "\{root}/\{rel_prefix}" }
  let entries = try {
    @fs.readdir(cur, sort=true)
  } catch {
    _ => return
  }
  for name in entries {
    if name == ".DS_Store" {
      continue
    }
    let rel = if rel_prefix.is_empty() { name } else { "\{rel_prefix}/\{name}" }
    let full = "\{root}/\{rel}"
    let k = try {
      @fs.kind(full)
    } catch {
      _ => continue
    }
    match k {
      @fs.FileKind::Directory => collect_files_b64(root, rel, out)
      @fs.FileKind::Regular =>
        try {
          let bytes = @fs.read_binary(full)
          let b64 = @lib.base64_encode(bytes)
          out.push(
            Json::object(
              Map([("path", Json::string(rel)), ("content_b64", Json::string(b64))]),
            ),
          )
        } catch {
          _ => ()
        }
      _ => ()
    }
  }
}

async fn collect_migrations_json(migs_dir : String) -> Array[Json] {
  let out : Array[Json] = []
  let entries = try {
    @fs.readdir(migs_dir, sort=true)
  } catch {
    _ => return out
  }
  for name in entries {
    if name.has_suffix(".sql") {
      try {
        let src = @fs.read_text("\{migs_dir}/\{name}")
        out.push(
          Json::object(
            Map([("name", Json::string(name)), ("source", Json::string(src))]),
          ),
        )
      } catch {
        _ => ()
      }
    }
  }
  out
}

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
        "register",
        about="Register an account and save a Personal Access Token locally",
        options=[
          @argparse.OptionArg::OptionArg("username", long="username", required=true),
          @argparse.OptionArg::OptionArg("email", long="email", default_values=["dev@local"]),
          @argparse.OptionArg::OptionArg("password", long="password", required=true),
        ],
      ),
      @argparse.Command::Command("whoami", about="Show current authenticated user"),
      @argparse.Command::Command(
        "init",
        about="Initialize a MoonBit full-stack project with cercis.json & SQL migration",
        options=[
          @argparse.OptionArg::OptionArg("dir", long="dir", default_values=["."]),
          @argparse.OptionArg::OptionArg("slug", long="slug", default_values=["my-app"]),
        ],
      ),
      @argparse.Command::Command(
        "apps",
        about="List all applications on the server",
      ),
      @argparse.Command::Command(
        "deploy",
        about="Build, package, and deploy a full-stack snapshot revision (SQLite CoW preview)",
        options=[
          @argparse.OptionArg::OptionArg("dir", long="dir", default_values=["."]),
          @argparse.OptionArg::OptionArg("summary", long="summary", default_values=[""]),
        ],
        flags=[
          @argparse.FlagArg::FlagArg("promote", long="promote", about="Promote immediately"),
          @argparse.FlagArg::FlagArg("create-if-missing", long="create-if-missing", about="Auto-create app"),
          @argparse.FlagArg::FlagArg("skip-build", long="skip-build", about="Skip build commands"),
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
        "doctor",
        about="Run live health diagnostic on an app",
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
    Some(("docs", _)) => {
      println(
        "# Cercis MoonBit Apps Compact Contract\n\n" +
        "1. `cercis init --dir . --slug my-app` -> generates `cercis.json` + `migrations/001_init.sql`.\n" +
        "2. `cercis deploy --dir . --create-if-missing` -> builds frontend & MoonBit WASI `.wasm`, forks SQLite DB via CoW (`reflink`/`copy`), applies checksummed `.sql` migrations.\n" +
        "3. `cercis promote <slug> <rev>` | `cercis rollback <slug>` | `cercis doctor <slug>`.\n" +
        "4. Per-app isolated auth lives at `/_cercis/auth/{register,login,logout,me,change-password,ui}`.\n" +
        "5. Periodic schedules live in `cercis.json` `schedules` array (`/_cercis/cron/<name>`).",
      )
    }
    Some(("register", sub)) => {
      let username = opt_val(sub, "username", "")
      let email = opt_val(sub, "email", "dev@local")
      let password = opt_val(sub, "password", "")
      let payload = Json::object(
        Map([
          ("username", Json::string(username)),
          ("email", Json::string(email)),
          ("password", Json::string(password)),
        ]),
      )
      let (resp, body) = @http.post_json(
        "\{server_url}/api/v1/auth/register",
        payload,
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
      let sess_tok = match doc {
        Object(m) =>
          match m.get("session_token") {
            Some(String(s)) => s
            _ => ""
          }
        _ => ""
      }
      // Exchange session for durable PAT
      let (presp, pbody) = @http.post_json(
        "\{server_url}/api/v1/tokens",
        Json::object(Map([("name", Json::string("cercis-moonbit-cli"))])),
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
          Object(m) =>
            match m.get("token") {
              Some(String(s)) => s
              _ => sess_tok
            }
          _ => sess_tok
        }
      } else {
        sess_tok
      }
      save_creds(server_url, pat)
      println("registered '\{username}' and saved token for \{server_url}")
    }
    Some(("whoami", _)) => {
      let (_, body) = @http.get(
        "\{server_url}/api/v1/auth/me",
        headers=auth_headers(token),
      ) catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
      println(body.text() catch { _ => "" })
    }
    Some(("apps", _)) => {
      let (_, body) = @http.get(
        "\{server_url}/api/v1/apps",
        headers=auth_headers(token),
      ) catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
      println(body.text() catch { _ => "" })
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
      let create_if_missing = sub.flags.get("create-if-missing").unwrap_or(false)
      let skip_build = sub.flags.get("skip-build").unwrap_or(false)

      let raw = try {
        @fs.read_text("\{dir}/cercis.json")
      } catch {
        err => {
          println("error: read \{dir}/cercis.json: \{err}")
          @env.exit(1)
        }
      }
      let manifest = match @core.CercisManifest::parse_json(raw) {
        Ok(m) => m
        Err(e) => {
          println("error: \{e.message}")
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
            Json::object(
              Map([
                ("slug", Json::string(manifest.slug)),
                ("name", Json::string(manifest.name)),
                ("api_prefix", Json::string(manifest.api_prefix)),
                ("auth_mode", Json::string(manifest.auth_mode.as_str())),
                ("auth_allow_signup", Json::boolean(manifest.auth_allow_signup)),
                ("auth_protect_api", Json::string(manifest.auth_protect_api.as_str())),
              ]),
            ),
            headers=auth_headers(token),
          )
        } catch {
          _ => ()
        }
      }
      let fe_files : Array[Json] = []
      collect_files_b64("\{dir}/\{manifest.frontend_dir}", "", fe_files)
      let migs = collect_migrations_json("\{dir}/\{manifest.migrations_dir}")
      let payload : Map[String, Json] = Map([
        ("summary", Json::string(summary)),
        ("promote", Json::boolean(promote)),
        ("frontend_files", Json::array(fe_files)),
        ("migrations", Json::array(migs)),
      ])
      match manifest.wasm_file {
        Some(wf) =>
          try {
            let wb = @fs.read_binary("\{dir}/\{wf}")
            payload["wasm_b64"] = Json::string(@lib.base64_encode(wb))
          } catch {
            _ => ()
          }
        None => ()
      }
      if !manifest.schedules.is_empty() {
        payload["schedules"] = Json::array(
          manifest.schedules.map(fn(s) { s.to_json_value() }),
        )
      }
      let (resp, body) = @http.post_json(
        "\{server_url}/api/v1/apps/\{manifest.slug}/revisions",
        Json::object(payload),
        headers=auth_headers(token),
      ) catch {
        err => {
          println("error: deploy request failed: \{err}")
          @env.exit(1)
        }
      }
      let txt = body.text() catch { _ => "" }
      if resp.code >= 400 {
        println("deploy failed (\{resp.code}): \{txt}")
        @env.exit(1)
      }
      println(txt)
    }
    Some(("promote", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let rev_str = opt_val(sub, "revision", "1")
      let mut rev_num = 0
      for c in rev_str {
        if c >= '0' && c <= '9' {
          rev_num = rev_num * 10 + (c.to_int() - '0'.to_int())
        }
      }
      let (_, body) = @http.post_json(
        "\{server_url}/api/v1/apps/\{slug}/promote",
        Json::object(Map([("revision_seq", Json::number(rev_num.to_double()))])),
        headers=auth_headers(token),
      ) catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
      println(body.text() catch { _ => "" })
    }
    Some(("rollback", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let (_, body) = @http.post_json(
        "\{server_url}/api/v1/apps/\{slug}/rollback",
        Json::object(Map([])),
        headers=auth_headers(token),
      ) catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
      println(body.text() catch { _ => "" })
    }
    Some(("doctor", sub)) => {
      let slug = opt_val(sub, "slug", "")
      let (resp, body) = @http.get(
        "\{server_url}/api/v1/apps/\{slug}",
        headers=auth_headers(token),
      ) catch {
        err => {
          println("error: \{err}")
          @env.exit(1)
        }
      }
      println("Doctor [\{slug}] HTTP \{resp.code}:")
      println(body.text() catch { _ => "" })
    }
    _ => println("run `cercis --help` for usage")
  }
}
